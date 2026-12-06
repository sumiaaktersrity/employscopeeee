// generatecv.js  (put next to server.js, like createcv.js)
// POST /api/cvgen
// Body (JSON): { requirements: ["ticked requirement", ...], templateId: 12 }
// Returns: application/pdf bytes (always exactly ONE A4 page)
//
// How it works:
//  - Gemini LOOKS at the saved template image and returns a style + layout description
//    (colors, font, header look, heading look, photo position, contact strip, date column)
//  - the same call picks the saved skills / experiences / participations that fit the ticked
//    requirements and sorts every ticked requirement into skill / experience / participation
//  - pdfkit draws the CV from that style + the profile data, then re-renders with a scale
//    factor until the content fills exactly one page
//  - the profile photo is drawn only when the template has a photo slot AND the user saved one

require('dotenv').config();

const express = require('express');
const PDFDocument = require('pdfkit');
const { supabase } = require('./config/supabase');
const { requireUser } = require('./middleware/auth');

const router = express.Router();

const GEMINI_API_KEY = process.env.GEMINI_API_KEY;
const GEMINI_MODEL = process.env.GEMINI_MODEL;
const MAX_IMAGE_BYTES = 5 * 1024 * 1024;

// Where the profile photo lives. CHANGE THESE TWO to match your /api/profile route:
//  - PHOTO_COLUMN: the UserInfo column that holds the photo path (or a full URL)
//  - PHOTO_BUCKET: the Supabase storage bucket that holds it
const PHOTO_COLUMN = process.env.PHOTO_COLUMN || 'photoPath';
const PHOTO_BUCKET = process.env.PHOTO_BUCKET || 'photos';

const httpError = (status, message) => Object.assign(new Error(message), { status });
const str = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

/* ---------------- profile (same data as GET /api/profile) ---------------- */
async function loadProfile(req) {
  const [infoRes, skillsRes] = await Promise.all([
    supabase.from('UserInfo').select('*').eq('id', req.userId).maybeSingle(),
    supabase.from('UserSkill').select('skillname').eq('userid', req.userId).eq('source', 'manual').order('id'),
  ]);
  if (infoRes.error) throw infoRes.error;
  if (skillsRes.error) throw skillsRes.error;
  const info = infoRes.data || {};

  let name = str(info.name, 200);
  if (!name) {
    const token = (req.header('authorization') || '').slice(7).trim();
    const { data } = await supabase.auth.getUser(token);
    name = str(data?.user?.user_metadata?.name, 200);
  }
  if (!name) throw httpError(400, 'Add your name in Pre Saved Information first.');

  const contacts = (info.contacts || []).filter((c) => c?.value);
  if (!contacts.some((c) => /email/i.test(c.label || ''))) {
    contacts.unshift({ label: 'Email', value: req.user.email });
  }

  return {
    name,
    contacts,
    address: str(info.address, 500),
    bio: str(info.bio, 2000),
    education: info.education || [],
    skills: skillsRes.data.map((r) => r.skillname),
    experiences: info.experiences || [],
    participations: info.participations || [],
    photoRef: info[PHOTO_COLUMN] || null,
  };
}

/* ---------------- template image (the saved template from the Saved screen) ---------------- */
async function loadImage(url) {
  let r;
  try {
    r = await fetch(url, { signal: AbortSignal.timeout(15000) });
  } catch {
    throw httpError(422, "Couldn't load the template image.");
  }
  if (!r.ok) throw httpError(422, "Couldn't load the template image.");
  const buf = Buffer.from(await r.arrayBuffer());
  if (buf.length > MAX_IMAGE_BYTES) throw httpError(422, 'Template image is too large.');

  let mime = (r.headers.get('content-type') || '').split(';')[0];
  if (!/^image\/(png|jpeg|webp)$/.test(mime)) {
    const ext = url.split('?')[0].split('.').pop().toLowerCase();
    mime = ext === 'png' ? 'image/png' : ext === 'webp' ? 'image/webp' : 'image/jpeg';
  }
  return { mime, b64: buf.toString('base64') };
}

/* ---------------- profile photo (pdfkit only draws PNG and JPEG) ---------------- */
async function loadPhoto(ref) {
  if (!ref || typeof ref !== 'string') return null;
  try {
    let url = ref;
    if (!/^https?:\/\//i.test(ref)) {
      const { data, error } = await supabase.storage.from(PHOTO_BUCKET).createSignedUrl(ref, 60);
      if (error || !data?.signedUrl) return null;
      url = data.signedUrl;
    }
    const r = await fetch(url, { signal: AbortSignal.timeout(15000) });
    if (!r.ok) return null;
    const buf = Buffer.from(await r.arrayBuffer());
    if (buf.length < 8 || buf.length > MAX_IMAGE_BYTES) return null;
    const isPng = buf[0] === 0x89 && buf[1] === 0x50;
    const isJpg = buf[0] === 0xff && buf[1] === 0xd8;
    return isPng || isJpg ? buf : null;
  } catch {
    return null;
  }
}

/* ---------------- Gemini ---------------- */
function buildPrompt(profile, requirements) {
  return `You build a CV for one target job from a candidate's saved profile.

Do three things.

1) STYLE: look at the attached CV template image and describe its look and layout.
2) CONTENT: pick the saved items that best prove the ticked job requirements.
3) TICKED: the candidate confirmed they fulfil EVERY ticked requirement. Decide where each one goes on the CV.

STRICT RULES
- Never invent facts, skills, employers, dates or numbers.
- "skills": strings copied EXACTLY from CANDIDATE SKILLS, most relevant first. Only relevant ones.
- "experiences" and "participations": choose by index from the lists, most relevant first.
  "text" may only tighten the wording of that same line (fix grammar, cut filler, lead with the
  relevant skills). It must keep every fact from the original line.
- At most 5 experiences and 3 participations picked from the saved lists.

STYLE RULES (look at the template image carefully)
- Colors are 6-digit hex like #1f3a5f.
- "font": Times-Roman if the template uses a serif font, Courier if monospace, otherwise Helvetica.
- "background": the page color. "text": the body text color. "accent": the strongest color (name, bars).
- "tint": a LIGHT fill color used for thin bars or the contact strip (light grey in many templates).
- "headerStyle": banner (name sits on a big colored band across the top), centered, or plain (left aligned).
- "headingStyle": how section titles look.
    underline = a line under the title,
    bar = title text inside a solid colored bar,
    tint = title text followed by a light bar that runs to the right edge,
    plain = just text.
- "photo": right or left if the template shows a profile photo (say where), none if it has no photo.
- "contactStrip": true if the contact details sit in a tinted strip, else false.
- "nameSpacing": true if the name is UPPERCASE with wide letter spacing, else false.
- "entryLayout": dates-left if education/work entries have a narrow column on the left
  (dates or school names) and details on the right, else stacked.

TICKED RULES (read carefully, this decides which CV section each line lands in)
Give one entry per ticked requirement. "index" = its position in TICKED REQUIREMENTS.
The word "experience" in a requirement does NOT make it an experience. Job posts write
"Experience with Docker" or "Knowledge of REST APIs" for tools and abilities, and those are SKILLS.

For each requirement ask these questions IN THIS ORDER and stop at the first YES:
 Q1. Is it a degree, certification, license, location, visa, salary, age or language-level requirement?
     -> type "none"
 Q2. Do the saved skills, or a saved experience/participation you picked, already show it?
     -> type "covered"
 Q3. Is it an activity OUTSIDE paid work: club, society, event, volunteering, competition, hackathon,
     open-source contribution, community or personal project?
     -> type "participation"
 Q4. Is it a LENGTH OF TIME or a described kind of PAST WORK: "3+ years of ...", "has led a team",
     "has shipped apps to production", "managed a budget", "worked in a startup"?
     -> type "experience"
 Q5. Anything else: a tool, technology, framework, library, language, platform, methodology, practice,
     or soft skill, even when written as "experience with X", "knowledge of X", "proficiency in X",
     "familiarity with X" or "ability to X".
     -> type "skill"   (this is the most common answer)

"text":
 - skill: the bare name only, max 5 words, no filler. Strip "experience with / knowledge of / proficiency
   in / familiarity with / strong". Example: "Experience using Flutter BLoC pattern" -> "Flutter BLoC".
   One skill per entry (do not join several skills with commas).
 - experience or participation: ONE line that states only what the requirement says. No employers,
   dates, numbers or tools that are not in the requirement.
 - covered and none: empty string.

EXAMPLES
 "Experience using Flutter BLoC design pattern"       -> skill, "Flutter BLoC"
 "Experience with GitHub and JIRA"                     -> skill, "GitHub, JIRA"
 "Experience in SCRUM and Agile methodologies"         -> skill, "Agile / Scrum"
 "Strong communication skills"                         -> skill, "Communication"
 "Experience working in a distributed/remote team"     -> skill, "Remote teamwork"
 "3+ years of mobile app development"                  -> experience, "3+ years of mobile app development"
 "Has led a small engineering team"                    -> experience, "Led a small engineering team"
 "Shipped apps to the App Store and Google Play"       -> experience, "Shipped apps to the App Store and Google Play"
 "Contributions to open-source Flutter projects"       -> participation, "Contributed to open-source Flutter projects"
 "Active in tech communities or hackathons"            -> participation, "Active in tech communities and hackathons"
 "Bachelor's degree in Computer Science"               -> none, ""

Reply with JSON only, exactly this shape:
{"style":{"font":"Helvetica","background":"#ffffff","text":"#222222","accent":"#1f3a5f","tint":"#e6e6e6","headerStyle":"plain","headingStyle":"tint","photo":"none","contactStrip":false,"nameSpacing":false,"entryLayout":"stacked"},
 "skills":["..."],
 "experiences":[{"index":0,"text":"..."}],
 "participations":[{"index":0,"text":"..."}],
 "ticked":[{"index":0,"type":"skill","text":"..."}]}

TICKED REQUIREMENTS:
${JSON.stringify(requirements.map((text, index) => ({ index, text })))}

CANDIDATE SKILLS:
${JSON.stringify(profile.skills)}

CANDIDATE EXPERIENCES (index = position):
${JSON.stringify(profile.experiences.map((text, index) => ({ index, text })))}

CANDIDATE PARTICIPATIONS (index = position):
${JSON.stringify(profile.participations.map((text, index) => ({ index, text })))}`;
}

async function callGemini(prompt, img) {
  if (!GEMINI_API_KEY) throw httpError(500, 'Server is missing GEMINI_API_KEY');
  const url = `https://generativelanguage.googleapis.com/v1beta/models/${GEMINI_MODEL}:generateContent`;
  const body = {
    contents: [{ parts: [{ text: prompt }, { inlineData: { mimeType: img.mime, data: img.b64 } }] }],
    generationConfig: { responseMimeType: 'application/json', temperature: 0 },
  };

  for (let attempt = 0; attempt < 2; attempt++) {
    let resp;
    try {
      resp = await fetch(url, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'x-goog-api-key': GEMINI_API_KEY },
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(60000),
      });
    } catch (e) {
      console.error('Gemini fetch failed:', e.cause || e);
      throw httpError(502, 'The AI service could not be reached');
    }
    if (resp.status === 429) throw httpError(429, 'AI limit reached. Try again in a minute.');
    if (!resp.ok) {
      console.error('Gemini error', resp.status, await resp.text().catch(() => ''));
      throw httpError(502, 'The AI service returned an error');
    }
    const data = await resp.json();
    const raw = data?.candidates?.[0]?.content?.parts?.map((p) => p.text || '').join('') || '';
    try {
      return JSON.parse(raw.replace(/```json|```/gi, '').trim());
    } catch {
      if (attempt === 1) throw httpError(502, 'The AI returned an unreadable answer');
    }
  }
}

/* ---------------- sanitize what Gemini returned ---------------- */
const FONTS = { Helvetica: 'Helvetica-Bold', 'Times-Roman': 'Times-Bold', Courier: 'Courier-Bold' };
const hex = (v, d) => (/^#[0-9a-f]{6}$/i.test(v || '') ? v : d);
const lum = (h) => {
  const n = parseInt(h.slice(1), 16);
  return 0.299 * (n >> 16) + 0.587 * ((n >> 8) & 255) + 0.114 * (n & 255);
};
// Blend color a toward color b by t (0..1).
const mix = (a, b, t) => {
  const pa = parseInt(a.slice(1), 16);
  const pb = parseInt(b.slice(1), 16);
  const ch = (s) => Math.round(((pa >> s) & 255) * (1 - t) + ((pb >> s) & 255) * t);
  return '#' + [16, 8, 0].map((s) => ch(s).toString(16).padStart(2, '0')).join('');
};

function cleanStyle(s = {}) {
  const st = {
    font: FONTS[s.font] ? s.font : 'Helvetica',
    background: hex(s.background, '#ffffff'),
    text: hex(s.text, '#222222'),
    accent: hex(s.accent, '#1f3a5f'),
    headerStyle: ['banner', 'centered', 'plain'].includes(s.headerStyle) ? s.headerStyle : 'plain',
    headingStyle: ['underline', 'bar', 'tint', 'plain'].includes(s.headingStyle) ? s.headingStyle : 'underline',
    photo: ['right', 'left', 'none'].includes(s.photo) ? s.photo : 'none',
    contactStrip: s.contactStrip === true,
    nameSpacing: s.nameSpacing === true,
    entryLayout: s.entryLayout === 'dates-left' ? 'dates-left' : 'stacked',
  };
  // Keep text and headings readable on the page color.
  const light = lum(st.background) > 128;
  if (Math.abs(lum(st.background) - lum(st.text)) < 100) st.text = light ? '#222222' : '#f5f5f5';
  if (st.headerStyle !== 'banner' && Math.abs(lum(st.background) - lum(st.accent)) < 60) {
    st.accent = light ? '#1f3a5f' : '#cfd8ff';
  }
  // Tint must be visible against the page but still light enough for text on top.
  const tint = hex(s.tint, '');
  st.tint = tint && Math.abs(lum(tint) - lum(st.background)) >= 8 ? tint : mix(st.background, st.text, 0.12);
  return st;
}

function pickLines(items, source, max) {
  const used = new Set();
  const out = [];
  for (const it of Array.isArray(items) ? items : []) {
    const i = Number(it?.index);
    if (!Number.isInteger(i) || i < 0 || i >= source.length || used.has(i)) continue;
    used.add(i);
    out.push(str(it.text, 2000) || source[i]);
    if (out.length >= max) break;
  }
  return out;
}

// Add `extra` lines after `base`, skipping case-insensitive duplicates.
function mergeUnique(base, extra) {
  const seen = new Set(base.map((x) => x.toLowerCase()));
  const out = [...base];
  for (const x of extra) {
    const k = x.toLowerCase();
    if (!seen.has(k)) {
      seen.add(k);
      out.push(x);
    }
  }
  return out;
}

/* ---------------- PDF ----------------
   S = font/size scale, G = extra spacing multiplier.
   Every size comes from Z, so nothing is hardcoded outside it.
   Returns { buf, pages }. */
function renderPdf(p, st, S, G, photo) {
  return new Promise((resolve, reject) => {
    const M = 36;
    const doc = new PDFDocument({ size: 'A4', margin: M, bufferPages: true });
    const chunks = [];
    let pages = 1;
    doc.on('data', (c) => chunks.push(c));
    doc.on('end', () => resolve({ buf: Buffer.concat(chunks), pages }));
    doc.on('error', reject);

    const R = st.font;
    const B = FONTS[st.font];
    const W = doc.page.width - M * 2;
    const Z = {
      name: 26 * S,
      contact: 9 * S,
      head: 11 * S,
      body: 10 * S,
      small: 9 * S,
      gap: 12 * S * G, // space between sections
      item: 4 * S * G, // space between items
      pad: 5 * S,
      lineGap: 1.5 * S,
    };
    const onAccent = lum(st.accent) > 160 ? '#16243b' : '#ffffff';

    const paintBg = () => {
      if (st.background.toLowerCase() === '#ffffff') return;
      doc.save().rect(0, 0, doc.page.width, doc.page.height).fill(st.background).restore();
    };
    paintBg();
    doc.on('pageAdded', paintBg);

    // Measure first, draw second: every box below is sized from the real text height.
    const measure = (txt, w, font, size, opts = {}) => {
      doc.font(font).fontSize(size);
      return doc.heightOfString(txt, { width: w, lineGap: Z.lineGap, ...opts });
    };
    const draw = (txt, x, y0, w, font, size, color, opts = {}) => {
      const h = measure(txt, w, font, size, opts);
      doc.font(font).fontSize(size).fillColor(color).text(txt, x, y0, { width: w, lineGap: Z.lineGap, ...opts });
      return h;
    };

    let y = M;

    /* ----- header: name, contacts, optional photo ----- */
    const hasPhoto = !!photo && st.photo !== 'none';
    const PW = 76 * S;
    const PH = 92 * S;
    const PGAP = 14 * S;
    const photoX = st.photo === 'left' ? M : M + W - PW;
    const textX = hasPhoto && st.photo === 'left' ? M + PW + PGAP : M;
    const textW = hasPhoto ? W - PW - PGAP : W;
    const align = st.headerStyle === 'centered' ? 'center' : 'left';
    const nameTxt = st.nameSpacing ? p.name.toUpperCase() : p.name;
    const nameOpts = { align, characterSpacing: st.nameSpacing ? 1.5 * S : 0, lineGap: 0 };
    const contacts = [...p.contacts.map((c) => (c.label ? `${c.label}: ${c.value}` : c.value)), p.address]
      .filter(Boolean)
      .join('   |   ');
    const contactOpts = { align };

    const drawPhoto = (x, y0) => {
      doc.save();
      try {
        doc.rect(x, y0, PW, PH).clip();
        doc.image(photo, x, y0, { cover: [PW, PH] });
      } catch (e) {
        console.error('Photo draw failed:', e.message);
      } finally {
        doc.restore();
      }
    };

    if (st.headerStyle === 'banner') {
      const pad = 16 * S;
      const nameH = measure(nameTxt, textW, B, Z.name, nameOpts);
      const cH = contacts ? measure(contacts, textW, R, Z.contact, contactOpts) : 0;
      const textH = nameH + (cH ? 5 * S + cH : 0);
      const bannerH = Math.max(textH, hasPhoto ? PH : 0) + pad * 2;
      doc.rect(0, 0, doc.page.width, bannerH).fill(st.accent);
      draw(nameTxt, textX, pad, textW, B, Z.name, onAccent, nameOpts);
      if (cH) draw(contacts, textX, pad + nameH + 5 * S, textW, R, Z.contact, onAccent, contactOpts);
      if (hasPhoto) drawPhoto(photoX, (bannerH - PH) / 2);
      y = bannerH + Z.gap;
    } else {
      let ty = M;
      ty += draw(nameTxt, textX, ty, textW, B, Z.name, st.accent, nameOpts) + 4 * S;
      if (contacts) {
        if (st.contactStrip) {
          const iw = textW - Z.pad * 2;
          const cH = measure(contacts, iw, R, Z.contact, contactOpts);
          doc.rect(textX, ty, textW, cH + Z.pad * 2).fill(st.tint);
          draw(contacts, textX + Z.pad, ty + Z.pad, iw, R, Z.contact, st.text, contactOpts);
          ty += cH + Z.pad * 2;
        } else {
          ty += draw(contacts, textX, ty, textW, R, Z.contact, st.text, contactOpts);
        }
      }
      if (hasPhoto) drawPhoto(photoX, M);
      y = Math.max(ty, hasPhoto ? M + PH : 0) + Z.gap;
    }

    /* ----- section heading (bars are sized from the text, so they never overlap it) ----- */
    const section = (title) => {
      const label = title.toUpperCase();
      const opts = { characterSpacing: 1 * S, lineBreak: false, lineGap: 0 };
      const lh = measure(label, W, B, Z.head, opts);
      doc.font(B).fontSize(Z.head);
      const lw = doc.widthOfString(label, { characterSpacing: 1 * S });

      if (st.headingStyle === 'bar') {
        const v = 3.5 * S;
        doc.rect(M, y, W, lh + v * 2).fill(st.accent);
        draw(label, M + 8 * S, y + v, W - 16 * S, B, Z.head, onAccent, opts);
        y += lh + v * 2 + Z.item * 2;
      } else if (st.headingStyle === 'tint') {
        draw(label, M, y, W, B, Z.head, st.text, opts);
        const x0 = M + lw + 8 * S;
        if (x0 < M + W - 10) doc.rect(x0, y + lh * 0.25, M + W - x0, lh * 0.5).fill(st.tint);
        y += lh + 6 * S;
      } else if (st.headingStyle === 'underline') {
        draw(label, M, y, W, B, Z.head, st.accent, opts);
        const ly = y + lh + 2 * S;
        doc.moveTo(M, ly).lineTo(M + W, ly).lineWidth(1).strokeColor(st.accent).stroke();
        y = ly + 6 * S;
      } else {
        draw(label, M, y, W, B, Z.head, st.accent, opts);
        y += lh + 4 * S;
      }
    };

    const paragraph = (t) => {
      y += draw(t, M, y, W, R, Z.body, st.text) + Z.gap;
    };

    const bullets = (items) => {
      const ind = 11 * S;
      for (const t of items) {
        const h = draw(t, M + ind, y, W - ind, R, Z.body, st.text);
        draw('\u2022', M + 2 * S, y, ind, R, Z.body, st.accent, { lineBreak: false });
        y += h + Z.item;
      }
      y += Z.gap - Z.item;
    };

    // Skills as a real list: bullets in columns, filled top-to-bottom.
    const skillList = (items) => {
      const maxLen = Math.max(...items.map((s) => s.length));
      const cols = items.length <= 3 ? 1 : items.length >= 7 && maxLen <= 22 ? 3 : 2;
      const colW = W / cols;
      const ind = 11 * S;
      const rows = Math.ceil(items.length / cols);
      const cell = (r, c) => items[c * rows + r];
      for (let r = 0; r < rows; r++) {
        let rowH = 0;
        for (let c = 0; c < cols; c++) {
          const t = cell(r, c);
          if (!t) continue;
          const x = M + c * colW;
          const h = draw(t, x + ind, y, colW - ind - 6 * S, R, Z.body, st.text);
          draw('\u2022', x + 2 * S, y, ind, R, Z.body, st.accent, { lineBreak: false });
          rowH = Math.max(rowH, h);
        }
        y += rowH + Z.item;
      }
      y += Z.gap - Z.item;
    };

    const education = (list) => {
      for (const e of list) {
        const degree = str(e.degree, 200) || 'Degree';
        const inst = str(e.institution, 200);
        const dates = e.start || e.end ? `${e.start || ''} - ${e.end || ''}` : '';
        const gpa = e.gpa ? `CGPA ${e.gpa}` : '';
        if (st.entryLayout === 'dates-left') {
          const LW = 100 * S;
          const RX = M + LW + 10 * S;
          const RW = W - LW - 10 * S;
          const left = [inst, dates].filter(Boolean).join('\n');
          const lh = left ? draw(left, M, y, LW, R, Z.small, st.text) : 0;
          let rh = draw(degree, RX, y, RW, B, Z.body, st.text);
          if (gpa) rh += draw(gpa, RX, y + rh, RW, R, Z.small, st.text);
          y += Math.max(lh, rh) + Z.item * 2;
        } else {
          y += draw(degree, M, y, W, B, Z.body, st.text);
          const line = [inst, dates, gpa].filter(Boolean).join('   |   ');
          if (line) y += draw(line, M, y, W, R, Z.small, st.text);
          y += Z.item * 2;
        }
      }
      y += Z.gap - Z.item * 2;
    };

    /* ----- body ----- */
    if (p.bio) {
      section('Summary');
      paragraph(p.bio);
    }
    // A section is drawn only if it has items, so a section that was empty in
    // Pre Saved Information appears as soon as a ticked requirement lands in it.
    if (p.skills.length) {
      section('Skills');
      skillList(p.skills);
    }
    if (p.experiences.length) {
      section('Experience');
      bullets(p.experiences);
    }
    if (p.participations.length) {
      section('Participations');
      bullets(p.participations);
    }
    const edu = p.education.filter((e) => e && Object.values(e).some(Boolean));
    if (edu.length) {
      section('Education');
      education(edu);
    }

    pages = doc.bufferedPageRange().count;
    doc.end();
  });
}

/* ---------------- fit to exactly one page ----------------
   1) if it overflows at the smallest font, drop the lowest-ranked PICKED items
      (never the lines that came from the ticked requirements)
   2) binary-search the biggest font scale that still fits one page
   3) binary-search extra spacing so a short CV fills the page instead of leaving a gap */
function trimOne(p) {
  if (p.partPicked > 0) {
    p.participations.splice(p.partPicked - 1, 1);
    p.partPicked--;
    return true;
  }
  if (p.expPicked > 1) {
    p.experiences.splice(p.expPicked - 1, 1);
    p.expPicked--;
    return true;
  }
  if (p.bio.length > 262) {
    p.bio = p.bio.slice(0, 260).replace(/\s+\S*$/, '') + '\u2026';
    return true;
  }
  return false;
}

async function renderFit(profile, st, photo) {
  const p = {
    ...profile,
    skills: [...profile.skills],
    experiences: [...profile.experiences],
    participations: [...profile.participations],
  };
  const SMIN = 0.85;
  const SMAX = 1.2;
  const GMAX = 2.2;

  let best = await renderPdf(p, st, SMIN, 1, photo);
  while (best.pages > 1 && trimOne(p)) best = await renderPdf(p, st, SMIN, 1, photo);

  if (best.pages > 1) {
    // Last resort: shrink below the normal floor.
    for (const s of [0.75, 0.65, 0.55]) {
      best = await renderPdf(p, st, s, 1, photo);
      if (best.pages === 1) break;
    }
    return best.buf;
  }

  let lo = SMIN;
  let hi = SMAX;
  for (let i = 0; i < 8; i++) {
    const mid = (lo + hi) / 2;
    const r = await renderPdf(p, st, mid, 1, photo);
    if (r.pages === 1) {
      best = r;
      lo = mid;
    } else hi = mid;
  }
  const S = lo;

  lo = 1;
  hi = GMAX;
  for (let i = 0; i < 7; i++) {
    const mid = (lo + hi) / 2;
    const r = await renderPdf(p, st, S, mid, photo);
    if (r.pages === 1) {
      best = r;
      lo = mid;
    } else hi = mid;
  }
  return best.buf;
}

/* ---------------- route ---------------- */
router.post('/', requireUser, async (req, res, next) => {
  try {
    const requirements = (Array.isArray(req.body?.requirements) ? req.body.requirements : [])
      .map((r) => str(r, 300))
      .filter(Boolean)
      .slice(0, 100);
    if (!requirements.length) throw httpError(400, 'Tick at least one requirement.');

    const templateId = Number(req.body?.templateId);
    if (!Number.isInteger(templateId)) throw httpError(400, 'Choose a template.');

    // Saved template picked on the Saved screen (Template table, owned by this user).
    const { data: tpl, error: tplErr } = await supabase
      .from('Template')
      .select('id, previewUrl')
      .eq('id', templateId)
      .eq('userId', req.userId)
      .maybeSingle();
    if (tplErr) throw tplErr;
    if (!tpl?.previewUrl) throw httpError(404, 'Template not found.');

    const [profile, img] = await Promise.all([loadProfile(req), loadImage(tpl.previewUrl)]);
    const [ai, photo] = await Promise.all([
      callGemini(buildPrompt(profile, requirements), img),
      loadPhoto(profile.photoRef),
    ]);

    // Saved skills Gemini picked (must come from the user's own list).
    const byLower = new Map(profile.skills.map((s) => [s.toLowerCase(), s]));
    let skills = (Array.isArray(ai.skills) ? ai.skills : [])
      .map((s) => byLower.get(String(s).trim().toLowerCase()))
      .filter(Boolean);
    skills = [...new Set(skills)];

    // Ticked requirements Gemini sorted into skill / experience / participation.
    const addedSkills = [];
    const addedExp = [];
    const addedPart = [];
    for (const t of Array.isArray(ai.ticked) ? ai.ticked : []) {
      const i = Number(t?.index);
      if (!Number.isInteger(i) || i < 0 || i >= requirements.length) continue;
      const type = String(t.type || '').trim().toLowerCase();
      const text = str(t.text, type === 'skill' ? 80 : 300);
      if (!text) continue;
      if (type === 'skill') {
        // "GitHub, JIRA" -> two separate list items
        for (const part of text.split(',')) {
          const s = part.trim();
          if (s) addedSkills.push(s);
        }
      } else if (type === 'experience') addedExp.push(text);
      else if (type === 'participation') addedPart.push(text);
    }

    skills = mergeUnique(skills, addedSkills);
    if (!skills.length) skills = profile.skills;

    const pickedExp = pickLines(ai.experiences, profile.experiences, 5);
    const pickedPart = pickLines(ai.participations, profile.participations, 3);
    let experiences = mergeUnique(pickedExp, addedExp);
    let expPicked = pickedExp.length;
    if (!experiences.length) {
      experiences = profile.experiences.slice(0, 3);
      expPicked = experiences.length;
    }
    const participations = mergeUnique(pickedPart, addedPart);

    // Photo is drawn only if the template has a photo slot (style.photo) and the user saved one.
    const pdf = await renderFit(
      { ...profile, skills, experiences, participations, expPicked, partPicked: pickedPart.length },
      cleanStyle(ai.style),
      photo
    );

    res.set({
      'Content-Type': 'application/pdf',
      'Content-Disposition': 'inline; filename="cv.pdf"',
    });
    res.send(pdf);
  } catch (e) {
    next(e);
  }
});

module.exports = router;