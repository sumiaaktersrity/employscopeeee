
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class JobListing {
  final int? id;
  final bool isSaved;
  final String title;
  final String company;
  final String location;
  final String description;
  final int matchPercent;
  final bool showMatch;

  const JobListing({
    this.id,
    this.isSaved = false,
    required this.title,
    required this.company,
    required this.location,
    this.description = '',
    this.matchPercent = 0,
    this.showMatch = true,
  });
}

class MatchedJobsSection extends StatelessWidget {
  final String title;
  final List<JobListing> jobs;
  final void Function(JobListing)? onTapJob;
  final void Function(JobListing)? onToggleSave;
  final void Function(JobListing)? onReport;
  final String? emptyText;

  const MatchedJobsSection({
    super.key,
    required this.title,
    required this.jobs,
    this.onTapJob,
    this.onToggleSave,
    this.onReport,
    this.emptyText,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: AppDecorations.card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.work_outline,
                    color: AppColors.textPrimary,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(title, style: AppTextStyles.sectionHeading),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (jobs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                emptyText ??
                    'No jobs to show yet. Upload and analyze your CV to see matches.',
                style: AppTextStyles.body,
              ),
            )
          else
            _CollapsibleJobList(
              jobs: jobs,
              onTapJob: onTapJob,
              onToggleSave: onToggleSave,
              onReport: onReport,
            ),
        ],
      ),
    );
  }
}

/// Shows the first [previewCount] jobs; the rest appear only after "See all".
class _CollapsibleJobList extends StatefulWidget {
  static const int previewCount = 4;

  final List<JobListing> jobs;
  final void Function(JobListing)? onTapJob;
  final void Function(JobListing)? onToggleSave;
  final void Function(JobListing)? onReport;

  const _CollapsibleJobList({
    required this.jobs,
    this.onTapJob,
    this.onToggleSave,
    this.onReport,
  });

  @override
  State<_CollapsibleJobList> createState() => _CollapsibleJobListState();
}

class _CollapsibleJobListState extends State<_CollapsibleJobList> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final jobs = widget.jobs;
    final canCollapse = jobs.length > _CollapsibleJobList.previewCount;
    final visible = (canCollapse && !_expanded)
        ? jobs.take(_CollapsibleJobList.previewCount).toList()
        : jobs;

    return Column(
      children: [
        for (int i = 0; i < visible.length; i++) ...[
          _JobTile(
            job: visible[i],
            onTap: () => widget.onTapJob?.call(visible[i]),
            onToggleSave: widget.onToggleSave == null
                ? null
                : () => widget.onToggleSave!(visible[i]),
            onReport: widget.onReport == null
                ? null
                : () => widget.onReport!(visible[i]),
          ),
          if (i != visible.length - 1)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(color: AppColors.cardBorder, height: 1),
            ),
        ],
        if (canCollapse)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text(
                  _expanded ? 'Show less' : 'See all (${jobs.length})',
                  style: const TextStyle(
                    color: AppColors.accentInfo,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _JobTile extends StatelessWidget {
  final JobListing job;
  final VoidCallback onTap;
  final VoidCallback? onToggleSave;
  final VoidCallback? onReport;

  const _JobTile({
    required this.job,
    required this.onTap,
    this.onToggleSave,
    this.onReport,
  });

  Color get _matchColor {
    if (job.matchPercent >= 75) return AppColors.accentGood;
    if (job.matchPercent >= 45) return AppColors.accentWarn;
    return AppColors.accentGap;
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.smallCard),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.06),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.business_outlined,
                color: AppColors.textSecondary,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    job.title,
                    style: AppTextStyles.body.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${job.company} · ${job.location}',
                    style: AppTextStyles.caption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (job.showMatch) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: _matchColor.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${job.matchPercent}%',
                  style: TextStyle(
                    color: _matchColor,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ] else if (onToggleSave == null)
              const Icon(
                Icons.chevron_right,
                color: AppColors.textSecondary,
                size: 20,
              ),
            if (onToggleSave != null)
              IconButton(
                onPressed: onToggleSave,
                tooltip: job.isSaved
                    ? 'Remove from targeted jobs'
                    : 'Target this job',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(
                  minWidth: 36,
                  minHeight: 36,
                ),
                icon: Icon(
                  job.isSaved
                      ? Icons.bookmark
                      : Icons.bookmark_border,
                  color: job.isSaved
                      ? AppColors.accentInfo
                      : AppColors.textSecondary,
                  size: 22,
                ),
              ),
            if (onReport != null)
              IconButton(
                onPressed: onReport,
                tooltip: 'Report this job',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(
                  minWidth: 36,
                  minHeight: 36,
                ),
                icon: const Icon(
                  Icons.flag_outlined,
                  color: AppColors.textSecondary,
                  size: 20,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
