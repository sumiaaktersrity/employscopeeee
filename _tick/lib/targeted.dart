import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app_theme.dart';
import 'services/api_client.dart';

class TargetedJobsPage extends StatefulWidget {
  const TargetedJobsPage({super.key});

  @override
  State<TargetedJobsPage> createState() => _TargetedJobsPageState();
}

class _TargetedJobsPageState extends State<TargetedJobsPage> {
  List<Map<String, dynamic>> _savedJobs = [];
  List<Map<String, dynamic>> _targetedSkills = [];

  bool _isLoading = true;
  bool _isLoadingSkills = false;

  final Set<int> _deletingJobs = {};
  final Set<int> _deletingSkills = {};
  final Set<int> _addingResources = {};
  final Set<int> _learningSkills = {};

  List<Map<String, dynamic>> get _jobSkills =>
      _targetedSkills.where((s) => s['source'] == 'job').toList();

  List<Map<String, dynamic>> get _manualSkills =>
      _targetedSkills.where((s) => s['source'] == 'manual').toList();

  @override
  void initState() {
    super.initState();
    _loadPage();
  }

  Future<void> _loadPage() async {
    await _loadSavedJobs();
    await _syncAndLoadSkills();
  }

  Future<void> _loadSavedJobs() async {
    try {
      final response = await ApiClient.dio.get('/api/jobs/saved');

      final jobs = (response.data['jobs'] as List? ?? [])
          .whereType<Map>()
          .map((job) => Map<String, dynamic>.from(job))
          .toList();

      if (!mounted) return;

      setState(() {
        _savedJobs = jobs;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() => _isLoading = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.messageFrom(e))),
      );
    }
  }

  Future<void> _syncAndLoadSkills() async {
    if (mounted) {
      setState(() => _isLoadingSkills = true);
    }

    try {
      // Derive any new skills from the user's currently saved jobs.
      await ApiClient.dio.post('/api/jobs/targeted-skills/sync');

      final response =
          await ApiClient.dio.get('/api/jobs/targeted-skills');

      final skills = (response.data['skills'] as List? ?? [])
          .whereType<Map>()
          .map((skill) => Map<String, dynamic>.from(skill))
          .toList();

      if (!mounted) return;

      setState(() {
        _targetedSkills = skills;
        _isLoadingSkills = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() => _isLoadingSkills = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.messageFrom(e))),
      );
    }
  }

  Future<void> _refreshPage() async {
    await _loadSavedJobs();
    await _syncAndLoadSkills();
  }

  Future<void> _removeSavedJob(int jobId) async {
    if (_deletingJobs.contains(jobId)) return;

    setState(() => _deletingJobs.add(jobId));

    try {
      await ApiClient.dio.delete('/api/jobs/$jobId/save');

      if (!mounted) return;

      setState(() {
        _savedJobs.removeWhere(
          (job) => (job['id'] as num?)?.toInt() == jobId,
        );
        _deletingJobs.remove(jobId);
      });

      // Previously derived targeted skills are intentionally retained.
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Job removed from Targeted Jobs.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() => _deletingJobs.remove(jobId));

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.messageFrom(e))),
      );
    }
  }

  Future<void> _addManualSkill() async {
    final controller = TextEditingController();

    final skillName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.bgTop,
        title: const Text(
          'Add Targeted Skill',
          style: AppTextStyles.sectionHeading,
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: AppTextStyles.body,
          decoration: const InputDecoration(
            hintText: 'Enter a skill',
            hintStyle: AppTextStyles.caption,
          ),
          onSubmitted: (value) =>
              Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );

    // NOTE: controller is intentionally NOT disposed here. The dialog is
    // still animating out when showDialog returns, and the TextField is
    // still using it. Disposing it here caused the
    // '_dependents.isEmpty' assertion.

    if (skillName == null || skillName.trim().isEmpty) return;

    try {
      await ApiClient.dio.post(
        '/api/jobs/targeted-skills',
        data: {'skilllName': skillName.trim()},
      );

      await _syncAndLoadSkills();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Targeted skill added.')),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.messageFrom(e))),
      );
    }
  }

  /// Tick mark: the skill is learned, so add it to the saved (presaved)
  /// skills. CV generation reads from there.
  Future<void> _markLearned(int skillId) async {
    if (_learningSkills.contains(skillId)) return;

    setState(() => _learningSkills.add(skillId));

    try {
      final response = await ApiClient.dio.post(
        '/api/jobs/targeted-skills/$skillId/learned',
      );

      if (!mounted) return;

      final name = (response.data['skillName'] ?? 'Skill').toString();

      setState(() {
        for (final skill in _targetedSkills) {
          if ((skill['id'] as num?)?.toInt() == skillId) {
            skill['learned'] = true;
          }
        }
        _learningSkills.remove(skillId);
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$name added to your saved skills for your CV.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() => _learningSkills.remove(skillId));

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.messageFrom(e))),
      );
    }
  }

  Future<void> _deleteSkill(int skillId) async {
    if (_deletingSkills.contains(skillId)) return;

    setState(() => _deletingSkills.add(skillId));

    try {
      await ApiClient.dio.delete(
        '/api/jobs/targeted-skills/$skillId',
      );

      if (!mounted) return;

      setState(() {
        _targetedSkills.removeWhere(
          (skill) => (skill['id'] as num?)?.toInt() == skillId,
        );
        _deletingSkills.remove(skillId);
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Targeted skill removed.')),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() => _deletingSkills.remove(skillId));

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.messageFrom(e))),
      );
    }
  }

  Future<void> _addResource(int skillId) async {
    final titleController = TextEditingController();
    final urlController = TextEditingController();

    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.bgTop,
        title: const Text(
          'Add Resource',
          style: AppTextStyles.sectionHeading,
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleController,
              style: AppTextStyles.body,
              decoration: const InputDecoration(
                hintText: 'Resource name (optional)',
                hintStyle: AppTextStyles.caption,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: urlController,
              keyboardType: TextInputType.url,
              style: AppTextStyles.body,
              decoration: const InputDecoration(
                hintText: 'https://example.com',
                hintStyle: AppTextStyles.caption,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(dialogContext, {
                'title': titleController.text.trim(),
                'url': urlController.text.trim(),
              });
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    // NOTE: controllers are intentionally NOT disposed here, same reason
    // as in _addManualSkill.

    if (result == null) return;

    final url = result['url'] ?? '';

    if (url.isEmpty ||
        Uri.tryParse(url)?.hasAbsolutePath != true ||
        !(url.startsWith('https://') || url.startsWith('http://'))) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid HTTP or HTTPS URL.')),
      );
      return;
    }

    setState(() => _addingResources.add(skillId));

    try {
      await ApiClient.dio.post(
        '/api/jobs/targeted-skills/$skillId/resources',
        data: {
          'url': url,
          'title': (result['title'] ?? '').isEmpty
              ? null
              : result['title'],
        },
      );

      await _syncAndLoadSkills();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Resource added.')),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.messageFrom(e))),
      );
    } finally {
      if (mounted) {
        setState(() => _addingResources.remove(skillId));
      }
    }
  }

  Future<void> _deleteResource(
    int skillId,
    int resourceId,
  ) async {
    try {
      await ApiClient.dio.delete(
        '/api/jobs/targeted-skills/$skillId/resources/$resourceId',
      );

      await _syncAndLoadSkills();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ApiClient.messageFrom(e))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgTop,
      body: Container(
        decoration: const BoxDecoration(
          gradient: AppColors.screenGradient,
        ),
        child: SafeArea(
          child: Column(
            children: [
              _buildHeader(),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _refreshPage,
                  color: AppColors.accentInfo,
                  child: _buildContent(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 20, 18),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(
              Icons.arrow_back_ios_new,
              color: AppColors.textPrimary,
              size: 20,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            'EmployScope',
            style: GoogleFonts.playwriteBeWal(
              fontSize: 18,
              color: const Color.fromARGB(255, 223, 218, 241),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(
          color: AppColors.accentInfo,
        ),
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 30),
      children: [
        _buildJobsSection(),
        const SizedBox(height: 28),
        _buildRecommendedSkillsSection(),
        const SizedBox(height: 28),
        _buildManualSkillsSection(),
      ],
    );
  }

  Widget _buildJobsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Targeted Jobs',
          style: AppTextStyles.screenTitle,
        ),
        const SizedBox(height: 6),
        Text(
          '${_savedJobs.length} saved '
          '${_savedJobs.length == 1 ? 'job' : 'jobs'}',
          style: AppTextStyles.body,
        ),
        const SizedBox(height: 20),
        if (_savedJobs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'No targeted jobs yet. Save jobs from Available Jobs '
              'using the bookmark icon.',
              style: AppTextStyles.body,
            ),
          )
        else
          ..._savedJobs.map(_buildJobCard),
      ],
    );
  }

  Widget _buildRecommendedSkillsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Recommended Skills from Jobs',
          style: AppTextStyles.sectionHeading,
        ),
        const SizedBox(height: 6),
        const Text(
          'Skills collected from the required skills of your saved jobs.',
          style: AppTextStyles.caption,
        ),
        const SizedBox(height: 14),
        if (_isLoadingSkills)
          const Center(
            child: CircularProgressIndicator(
              color: AppColors.accentInfo,
            ),
          )
        else if (_jobSkills.isEmpty)
          const Text(
            'No recommended skills yet. Save jobs with listed skills '
            'to see recommendations here.',
            style: AppTextStyles.body,
          )
        else
          ..._jobSkills.map(_buildSkillCard),
      ],
    );
  }

  Widget _buildManualSkillsSection() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: AppDecorations.card(radius: AppRadii.smallCard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Add Your Targeted Skill',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Add a targeted skill',
                onPressed: _addManualSkill,
                icon: const Icon(
                  Icons.add_circle,
                  color: AppColors.accentInfo,
                  size: 30,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Add skills you want to learn independently.',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 14),
          if (_manualSkills.isEmpty)
            const Text(
              'You have not added any skills manually.',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
              ),
            )
          else
            ..._manualSkills.map(_buildSkillCard),
        ],
      ),
    );
  }

  Widget _buildSkillCard(Map<String, dynamic> skill) {
    final skillId = (skill['id'] as num?)?.toInt();
    final name = (skill['skilllName'] ?? '').toString();
    final resources = (skill['resources'] as List? ?? [])
        .whereType<Map>()
        .map((r) => Map<String, dynamic>.from(r))
        .toList();

    final isDeleting =
        skillId != null && _deletingSkills.contains(skillId);
    final isLearned = skill['learned'] == true;
    final isLearning =
        skillId != null && _learningSkills.contains(skillId);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: AppDecorations.card(radius: AppRadii.smallCard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: AppTextStyles.body.copyWith(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ),
              IconButton(
                tooltip: isLearned
                    ? 'Learned - saved for your CV'
                    : 'Mark as learned (adds it to your CV skills)',
                onPressed: skillId == null || isLearned || isLearning
                    ? null
                    : () => _markLearned(skillId),
                icon: isLearning
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(
                        isLearned
                            ? Icons.check_circle
                            : Icons.check_circle_outline,
                        color: isLearned
                            ? AppColors.accentGood
                            : AppColors.accentInfo,
                      ),
              ),
              IconButton(
                tooltip: 'Remove skill',
                onPressed: skillId == null || isDeleting
                    ? null
                    : () => _deleteSkill(skillId),
                icon: isDeleting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(
                        Icons.delete_outline,
                        color: AppColors.accentGap,
                      ),
              ),
            ],
          ),
          const Divider(color: AppColors.cardBorder),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Resources',
                  style: AppTextStyles.caption,
                ),
              ),
              if (skillId != null)
                IconButton(
                  tooltip: 'Add resource',
                  onPressed: _addingResources.contains(skillId)
                      ? null
                      : () => _addResource(skillId),
                  icon: const Icon(
                    Icons.add,
                    color: AppColors.accentInfo,
                  ),
                ),
            ],
          ),
          if (resources.isEmpty)
            const Text(
              'No resource assigned.',
              style: AppTextStyles.caption,
            )
          else
            ...resources.map((resource) {
              final resourceId =
                  (resource['id'] as num?)?.toInt();
              final url = (resource['url'] ?? '').toString();
              final title = (resource['title'] ?? '').toString();

              return Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    const Icon(
                      Icons.link,
                      color: AppColors.accentInfo,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: InkWell(
                        onTap: url.isEmpty
                            ? null
                            : () => ScaffoldMessenger.of(context)
                                .showSnackBar(
                                  SnackBar(content: Text(url)),
                                ),
                        child: Text(
                          title.isEmpty ? url : title,
                          style: AppTextStyles.caption.copyWith(
                            color: AppColors.accentInfo,
                            decoration: TextDecoration.underline,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    if (resourceId != null && skillId != null)
                      IconButton(
                        tooltip: 'Remove resource',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            _deleteResource(skillId, resourceId),
                        icon: const Icon(
                          Icons.close,
                          size: 18,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildJobCard(Map<String, dynamic> job) {
    final int? jobId = (job['id'] as num?)?.toInt();

    final title = (job['title'] ?? 'Untitled position').toString();
    final company = (job['company'] ?? 'Unknown company').toString();
    final location =
        (job['location'] ?? 'Location not specified').toString();
    final description = (job['description'] ?? '').toString();

    final skills = (job['skills'] as List? ?? [])
        .whereType<Map>()
        .map((skill) => Map<String, dynamic>.from(skill))
        .toList();

    final isDeleting =
        jobId != null && _deletingJobs.contains(jobId);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: AppDecorations.card(radius: AppRadii.smallCard),
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 8,
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        iconColor: AppColors.accentInfo,
        collapsedIconColor: AppColors.textSecondary,
        title: Text(
          title,
          style: AppTextStyles.body.copyWith(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                company,
                style: AppTextStyles.body.copyWith(
                  color: AppColors.accentInfo,
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  const Icon(
                    Icons.location_on_outlined,
                    size: 14,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(location, style: AppTextStyles.caption),
                  ),
                ],
              ),
            ],
          ),
        ),
        trailing: IconButton(
          tooltip: 'Remove from Targeted Jobs',
          onPressed: jobId == null || isDeleting
              ? null
              : () => _removeSavedJob(jobId),
          icon: isDeleting
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.accentGap,
                  ),
                )
              : const Icon(
                  Icons.delete_outline,
                  color: AppColors.accentGap,
                ),
        ),
        children: [
          const Divider(color: AppColors.cardBorder),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Job Description',
              style: AppTextStyles.sectionHeading,
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              description.isEmpty
                  ? 'No job description is available.'
                  : description,
              style: AppTextStyles.body.copyWith(height: 1.6),
            ),
          ),
          if (skills.isNotEmpty) ...[
            const SizedBox(height: 20),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Required Skills',
                style: AppTextStyles.sectionHeading,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: skills.map((skill) {
                final name = (skill['name'] ?? '').toString();
                final required = skill['required'] == true;

                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.accentInfo.withOpacity(0.13),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.cardBorder),
                  ),
                  child: Text(
                    required ? name : '$name (Optional)',
                    style: AppTextStyles.caption.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }
}