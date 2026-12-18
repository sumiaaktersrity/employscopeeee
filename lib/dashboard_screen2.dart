
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '/services/models.dart';
import '/services/api_client.dart';
import '/services/cv_service.dart';
import 'services/job_service.dart';
import 'app_theme.dart';
import 'services/auth_service.dart';
import 'cv_upload_button.dart';
import 'widgets/cv_analysis_results.dart';
import '/widgets/matched_jobs_section.dart';

/// Week 6 Dashboard: identical layout/theme to Week 5, now driven by the
/// Express + Supabase backend (upload -> parse -> analyze -> matched jobs).
class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final _cvService = CvService();
  final _jobService = JobService();

  static const _maxBytes = 5 * 1024 * 1024;

  CvRecord? _cv;
  bool _isUploading = false;
  bool _isAnalyzing = false;
  CvAnalysis? _analysis;
  List<JobModel> _matchedJobs = [];
  List<JobModel> _postedJobs = [];
  List<JobModel> _savedJobs = [];

  bool get _hasAnalysis => _analysis != null;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  /// Load posted jobs, and restore the user's latest CV + analysis if any.
  Future<void> _bootstrap() async {
    try {
      final jobs = await _jobService.listJobs();
      final latest = await _cvService.latest();
      if (!mounted) return;
      setState(() {
        _postedJobs = jobs;
        _cv = latest.cv;
        if (latest.bundle != null) {
          _analysis = latest.bundle!.analysis;
          _matchedJobs = latest.bundle!.matchedJobs;
        }
      });
    } catch (e) {
      _toast(ApiClient.messageFrom(e));
    }
    await _loadSaved();
  }

  /// Load saved/targeted jobs.
  Future<void> _loadSaved() async {
    try {
      final saved = await _jobService.listSaved();
      if (!mounted) return;
      setState(() => _savedJobs = saved);
    } catch (e) {
      _toast(ApiClient.messageFrom(e));
    }
  }

  /// Bookmark / un-bookmark a job (optimistic, reverts on error).
  Future<void> _toggleSave(JobListing l) async {
    final id = l.id;
    if (id == null) return;

    final previous = List<JobModel>.from(_savedJobs);
    final wasSaved = previous.any((j) => j.id == id);

    if (!wasSaved) {
      final src = [..._matchedJobs, ..._postedJobs].where((j) => j.id == id);
      if (src.isEmpty) return;
      final j = src.first;
      setState(() => _savedJobs = [
            JobModel(
                id: j.id,
                title: j.title,
                company: j.company,
                location: j.location),
            ...previous,
          ]);
    } else {
      setState(() => _savedJobs = previous.where((j) => j.id != id).toList());
    }

    try {
      if (wasSaved) {
        await _jobService.unsaveJob(id);
      } else {
        await _jobService.saveJob(id);
      }
    } catch (e) {
      if (mounted) setState(() => _savedJobs = previous);
      _toast(ApiClient.messageFrom(e));
    }
  }

  /// Job description in a themed bottom sheet.
  void _showJobDetails(JobListing l, {bool withSkillGap = false}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _JobDetailsSheet(
        job: l,
        onSkillGap: withSkillGap && l.id != null
            ? () {
                Navigator.pop(sheetContext);
                _showSkillGap(l);
              }
            : null,
      ),
    );
  }

  /// Skill gap + recommendations for a targeted job.
  void _showSkillGap(JobListing l) {
    final id = l.id;
    if (id == null) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SkillGapSheet(
        title: l.title,
        company: l.company,
        future: _jobService.skillGap(id),
      ),
    );
  }

  /// Submit a report for this job to the backend.
  Future<void> _reportJob(JobListing job) async {
    const reasons = [
      'Misleading salary or job information',
      'Employer is asking for payment or registration fees',
      'False or inaccurate company information',
      'Suspicious or potentially fraudulent job',
      'Inappropriate or misleading job description',
      'Other',
    ];

    String selectedReason = reasons.first;
    final detailsController = TextEditingController();

    try {
      final submitted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              return AlertDialog(
                backgroundColor: AppColors.drawerFill,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: const BorderSide(color: AppColors.cardBorder),
                ),
                title: const Text(
                  'Report Job',
                  style: AppTextStyles.sectionHeading,
                ),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        job.title,
                        style: AppTextStyles.body.copyWith(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(job.company, style: AppTextStyles.caption),
                      const SizedBox(height: 18),
                      const Text(
                        'Why are you reporting this job?',
                        style: AppTextStyles.body,
                      ),
                      const SizedBox(height: 8),
                      ...reasons.map(
                        (reason) => RadioListTile<String>(
                          value: reason,
                          groupValue: selectedReason,
                          onChanged: (value) {
                            if (value == null) return;
                            setDialogState(() {
                              selectedReason = value;
                            });
                          },
                          title: Text(
                            reason,
                            style: AppTextStyles.body.copyWith(
                              color: AppColors.textPrimary,
                            ),
                          ),
                          activeColor: AppColors.accentInfo,
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Additional details (optional)',
                        style: AppTextStyles.body,
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: detailsController,
                        maxLines: 3,
                        style: AppTextStyles.body.copyWith(
                          color: AppColors.textPrimary,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Provide more information...',
                          hintStyle: AppTextStyles.caption,
                          filled: true,
                          fillColor: AppColors.bgTop,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: AppColors.cardBorder,
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: AppColors.cardBorder,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: AppColors.accentInfo,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext, false),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.accentInfo,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: const Text('Submit Report'),
                  ),
                ],
              );
            },
          );
        },
      );

      if (submitted != true || !mounted) return;

      final details = detailsController.text.trim();
      final reportReason = details.isEmpty
          ? selectedReason
          : '$selectedReason\nAdditional details: $details';

      final jobId = job.id;
      if (jobId == null) {
        _toast('Unable to submit report: this job has no valid ID.');
        return;
      }

      try {
        await ApiClient.dio.post(
          '/api/jobs/$jobId/report',
          data: {'reason': reportReason},
        );

        if (mounted) {
          _toast('Your report has been submitted successfully.');
        }
      } catch (e) {
        if (mounted) {
          _toast(ApiClient.messageFrom(e));
        }
      }
    } finally {
      detailsController.dispose();
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _pickFile() async {
    // file_picker 12+: FilePicker.pickFile returns PlatformFile? directly
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'docx'],
    );
    if (file == null) return;

    // Bytes are read lazily now, and the size check uses the actual length.
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) return _toast('Could not read the selected file.');
    if (bytes.length > _maxBytes) return _toast('File is larger than 5MB.');

    setState(() => _isUploading = true);
    try {
      final cv = await _cvService.upload(file);
      if (!mounted) return;
      setState(() {
        _cv = cv;
        _analysis = null;
        _matchedJobs = [];
      });
    } catch (e) {
      _toast(ApiClient.messageFrom(e));
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _analyze() async {
    final cv = _cv;
    if (cv == null || _isAnalyzing) return;
    setState(() => _isAnalyzing = true);
    try {
      final bundle = await _cvService.analyze(cv.id);
      if (!mounted) return;
      setState(() {
        _analysis = bundle.analysis;
        _matchedJobs = bundle.matchedJobs;
      });
    } catch (e) {
      _toast(ApiClient.messageFrom(e));
    } finally {
      if (mounted) setState(() => _isAnalyzing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final analysis = _analysis;
    final savedIds = _savedJobs.map((j) => j.id).toSet();

    return Scaffold(
      backgroundColor: AppColors.bgTop,
      drawer: const _AppDrawer(),
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.screenGradient),
        child: SafeArea(
          child: Column(
            children: [
              _DashboardHeader(),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _bootstrap,
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Your CV & Job Matches',
                          style: AppTextStyles.screenTitle,
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Upload your CV to get an instant match score and tailored job recommendations.',
                          style: AppTextStyles.body,
                        ),
                        const SizedBox(height: 20),

                        // 1. Upload button
                        CVUploadButton(
                          fileName: _cv?.fileName,
                          isUploading: _isUploading || _isAnalyzing,
                          onPickFile: _pickFile,
                          onAnalyze: _analyze,
                        ),

                        const SizedBox(height: 20),

                        // 2. Analysis results
                        if (analysis != null) ...[
                          CVAnalysisResults(
                            matchScore: analysis.score,
                            skills: analysis.skillTags,
                            suggestions: analysis.suggestions,
                          ),
                          const SizedBox(height: 20),
                        ],

                        // 3. Matched / Posted jobs
                        MatchedJobsSection(
                          title: _hasAnalysis ? 'Matched Jobs' : 'Posted Jobs',
                          onTapJob: _showJobDetails,
                          onToggleSave: _toggleSave,
                          onReport: _reportJob,
                          jobs: (_hasAnalysis ? _matchedJobs : _postedJobs)
                              .map((j) =>
                                  j.toListing(isSaved: savedIds.contains(j.id)))
                              .toList(),
                        ),

                        const SizedBox(height: 20),

                        // 4. Targeted jobs
                        MatchedJobsSection(
                          title: 'Targeted Jobs',
                          emptyText:
                              'No targeted jobs yet. Tap the bookmark on any job to save it here.',
                          onToggleSave: _toggleSave,
                          onTapJob: (l) => _showJobDetails(l, withSkillGap: true),
                          onReport: _reportJob,
                          jobs: _savedJobs
                              .map((j) => j.toListing(isSaved: true))
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Header bar: hamburger + cursive "EmployScope" wordmark.
class _DashboardHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 20, 8),
      child: Row(
        children: [
          Builder(
            builder: (context) => IconButton(
              icon: const Icon(Icons.menu, color: AppColors.textPrimary),
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),
          const SizedBox(width: 4),
          Text('EmployScope', style: AppTextStyles.logo),
        ],
      ),
    );
  }
}

/// Drawer: solid navy fill, cursive logo, divider, icon + label nav items.
class _AppDrawer extends StatelessWidget {
  const _AppDrawer();

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: AppColors.drawerFill,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('EmployScope', style: AppTextStyles.logo),
              const SizedBox(height: 24),
              const Divider(color: AppColors.cardBorder, height: 1),
              const SizedBox(height: 12),
              _DrawerItem(
                icon: Icons.logout,
                label: 'Logout',
                onTap: () => logout(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _DrawerItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Icon(icon, color: AppColors.textPrimary, size: 20),
            const SizedBox(width: 16),
            Text(
              label,
              style: AppTextStyles.body.copyWith(color: AppColors.textPrimary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Job description sheet, same look as the skill-gap sheet.
class _JobDetailsSheet extends StatelessWidget {
  final JobListing job;
  final VoidCallback? onSkillGap;

  const _JobDetailsSheet({required this.job, this.onSkillGap});

  @override
  Widget build(BuildContext context) {
    final description = job.description.trim();
    final place = job.location.trim();
    return ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        decoration: const BoxDecoration(
          color: AppColors.drawerFill,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(job.title, style: AppTextStyles.sectionHeading),
              const SizedBox(height: 4),
              Text(
                place.isEmpty ? job.company : '${job.company} · $place',
                style: AppTextStyles.body,
              ),
              const SizedBox(height: 16),
              const Divider(color: AppColors.cardBorder, height: 1),
              const SizedBox(height: 16),
              const Text('Job description', style: AppTextStyles.sectionHeading),
              const SizedBox(height: 10),
              Text(
                description.isEmpty
                    ? 'No description was provided for this job.'
                    : description,
                style: AppTextStyles.body.copyWith(height: 1.5),
              ),
              if (onSkillGap != null) ...[
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: onSkillGap,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textPrimary,
                      side: const BorderSide(
                          color: AppColors.secondaryButtonBorder),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppRadii.pillButton),
                      ),
                    ),
                    child: const Text('Skill gap & recommendations'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Week 11: bottom sheet showing skill gap + learning recommendations.
class _SkillGapSheet extends StatelessWidget {
  final String title;
  final String company;
  final Future<SkillGap> future;

  const _SkillGapSheet({
    required this.title,
    required this.company,
    required this.future,
  });

  Color _color(int p) => p >= 75
      ? AppColors.accentGood
      : p >= 45
          ? AppColors.accentWarn
          : AppColors.accentGap;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        decoration: const BoxDecoration(
          color: AppColors.drawerFill,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Skill Gap & Recommendations',
                style: AppTextStyles.sectionHeading,
              ),
              const SizedBox(height: 4),
              Text('$title · $company', style: AppTextStyles.body),
              const SizedBox(height: 16),
              FutureBuilder<SkillGap>(
                future: future,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (snap.hasError) {
                    return Text(
                      ApiClient.messageFrom(snap.error!),
                      style: AppTextStyles.body.copyWith(
                        color: AppColors.accentGap,
                      ),
                    );
                  }
                  return _content(snap.data!);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(String t) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 10),
        child: Text(t, style: AppTextStyles.sectionHeading),
      );

  Widget _chips(List<String> names, SkillTagType type) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: names.map((n) => SkillChip(tag: SkillTag(n, type))).toList(),
      );

  Widget _content(SkillGap g) {
    if (g.totalSkills == 0) {
      return const Text(
        'This job has no listed skills to compare with your CV yet.',
        style: AppTextStyles.body,
      );
    }

    final noGap = g.missingRequired.isEmpty && g.missingOptional.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ScoreRing(score: g.matchPercent, color: _color(g.matchPercent)),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                '${g.matchPercent}% skill match\nYou have ${g.matchedSkills.length} of ${g.totalSkills} skills this job lists.',
                style: AppTextStyles.body,
              ),
            ),
          ],
        ),
        if (g.matchedSkills.isNotEmpty) ...[
          _heading('Skills you have'),
          _chips(g.matchedSkills, SkillTagType.matched),
        ],
        if (g.missingRequired.isNotEmpty) ...[
          _heading('Required skills you are missing'),
          _chips(g.missingRequired, SkillTagType.missing),
        ],
        if (g.missingOptional.isNotEmpty) ...[
          _heading('Nice-to-have skills'),
          _chips(g.missingOptional, SkillTagType.suggested),
        ],
        if (noGap) ...[
          _heading('No skill gap'),
          const Text(
            'Your CV covers every skill this job lists. Great match!',
            style: AppTextStyles.body,
          ),
        ],
        if (g.recommendations.isNotEmpty) ...[
          _heading('What to learn next'),
          ...g.recommendations.map(
            (r) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.arrow_right_rounded,
                    color: AppColors.accentInfo,
                    size: 20,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r.required ? r.skill : '${r.skill} (nice to have)',
                          style: AppTextStyles.body.copyWith(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(r.tip, style: AppTextStyles.body),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!g.aiGenerated)
            const Text(
              'General tips shown (AI tips are unavailable right now).',
              style: AppTextStyles.caption,
            ),
        ],
      ],
    );
  }
}
