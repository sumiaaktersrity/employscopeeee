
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
  bool _isLoading = true;
  final Set<int> _deletingJobs = {};

  @override
  void initState() {
    super.initState();
    _loadSavedJobs();
  }

  // Load all jobs saved by the current user.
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

  // Remove a job from Targeted Jobs only.
  // The actual job listing remains in Available Jobs.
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
                  onRefresh: _loadSavedJobs,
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

  // EmployScope logo and back button.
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

    if (_savedJobs.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 100),

          const Icon(
            Icons.bookmark_border,
            size: 65,
            color: AppColors.textSecondary,
          ),

          const SizedBox(height: 20),

          const Center(
            child: Text(
              'No targeted jobs yet',
              style: AppTextStyles.sectionHeading,
            ),
          ),

          const SizedBox(height: 10),

          const Text(
            'Save jobs from Available Jobs using the bookmark icon. '
            'They will appear here.',
            textAlign: TextAlign.center,
            style: AppTextStyles.body,
          ),
        ],
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 30),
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

        ..._savedJobs.map(_buildJobCard),
      ],
    );
  }

  Widget _buildJobCard(Map<String, dynamic> job) {
    final int? jobId = (job['id'] as num?)?.toInt();

    final title = (job['title'] ?? 'Untitled position').toString();
    final company = (job['company'] ?? 'Unknown company').toString();
    final location = (job['location'] ?? 'Location not specified').toString();
    final description = (job['description'] ?? '').toString();

    final skills = (job['skills'] as List? ?? [])
        .whereType<Map>()
        .map((skill) => Map<String, dynamic>.from(skill))
        .toList();

    final isDeleting =
        jobId != null && _deletingJobs.contains(jobId);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: AppDecorations.card(
        radius: AppRadii.smallCard,
      ),
      child: Theme(
        data: Theme.of(context).copyWith(
          dividerColor: Colors.transparent,
        ),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          childrenPadding: const EdgeInsets.fromLTRB(
            16, 0, 16, 18,
          ),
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
                      child: Text(
                        location,
                        style: AppTextStyles.caption,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // The delete icon removes only the saved relationship.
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
                style: AppTextStyles.body.copyWith(
                  height: 1.6,
                ),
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
                  final name =
                      (skill['name'] ?? '').toString();

                  final required = skill['required'] == true;

                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.accentInfo.withOpacity(0.13),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.cardBorder,
                      ),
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
      ),
    );
  }
}
