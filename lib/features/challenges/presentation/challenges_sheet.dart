// lib/features/challenges/presentation/challenges_sheet.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../services/haptic_feedback_service.dart';
import '../../../util/design_constants.dart';
import '../../looksmaxing/data/look_photo_service.dart';
import '../data/challenge_service.dart';
import '../data/pvp_challenge_service.dart';
import '../domain/face_rating_progress.dart';

enum ChallengesSheetMode {
  all,
  pvpOnly,
  missionsOnly,
}

/// Modal sheet for 1v1 PvP Friend Challenges and/or Daily Consistency Missions.
class ChallengesSheet extends StatefulWidget {
  /// Tab to open on when in [ChallengesSheetMode.all].
  final int initialTab;
  final ChallengesSheetMode mode;

  const ChallengesSheet({
    super.key,
    this.initialTab = 0,
    this.mode = ChallengesSheetMode.all,
  });

  static Future<void> show(
    BuildContext context, {
    int initialTab = 0,
    ChallengesSheetMode mode = ChallengesSheetMode.all,
  }) {
    HapticFeedbackService.instance.lightImpact();
    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ChallengesSheet(initialTab: initialTab, mode: mode),
    );
  }

  /// Opens the dedicated 1v1 Duels sheet without the segmented tab bar.
  static Future<void> showPvPDuels(BuildContext context) {
    return show(context, initialTab: 0, mode: ChallengesSheetMode.pvpOnly);
  }

  /// Opens the dedicated Daily Missions & Streak sheet without the segmented tab bar.
  static Future<void> showDailyMissions(BuildContext context) {
    return show(context, initialTab: 1, mode: ChallengesSheetMode.missionsOnly);
  }

  @override
  State<ChallengesSheet> createState() => _ChallengesSheetState();
}

class _ChallengesSheetState extends State<ChallengesSheet>
    with SingleTickerProviderStateMixin {
  TabController? _tabController;

  @override
  void initState() {
    super.initState();
    if (widget.mode == ChallengesSheetMode.all) {
      _tabController = TabController(
        length: 2,
        vsync: this,
        initialIndex: widget.initialTab,
      );
    }
  }

  @override
  void dispose() {
    _tabController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenHeight = MediaQuery.of(context).size.height;

    return Container(
      height: screenHeight * 0.85,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF12151B) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.black.withValues(alpha: 0.08),
          width: 1,
        ),
      ),
      child: Column(
        children: [
          const SizedBox(height: 12),
          // Drag handle
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.2)
                    : Colors.black.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Header Row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                if (widget.mode == ChallengesSheetMode.missionsOnly)
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDark ? const Color(0xFF151D2E) : const Color(0xFFEFF6FF),
                      border: Border.all(
                        color: DesignConstants.streakAccentColor.withValues(alpha: isDark ? 0.45 : 0.35),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: DesignConstants.streakAccentColor.withValues(alpha: isDark ? 0.25 : 0.12),
                          blurRadius: 10,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: const Center(
                      child: Icon(
                        LucideIcons.flame,
                        size: 21,
                        color: DesignConstants.streakAccentColor,
                      ),
                    ),
                  )
                else
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDark ? const Color(0xFF151D2E) : const Color(0xFFEFF6FF),
                      border: Border.all(
                        color: const Color(0xFF3B82F6).withValues(alpha: isDark ? 0.45 : 0.35),
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF3B82F6).withValues(alpha: isDark ? 0.25 : 0.12),
                          blurRadius: 10,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Center(
                      child: widget.mode == ChallengesSheetMode.pvpOnly
                          ? Icon(
                              LucideIcons.swords,
                              size: 20,
                              color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
                            )
                          : Image.asset(
                              'assets/images/challenge_goal_icon.png',
                              width: 23,
                              height: 23,
                              color: isDark ? const Color(0xFF60A5FA) : const Color(0xFF2563EB),
                              fit: BoxFit.contain,
                            ),
                    ),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.mode == ChallengesSheetMode.missionsOnly
                            ? 'Daily Missions'
                            : (widget.mode == ChallengesSheetMode.pvpOnly
                                ? '1v1 Duels'
                                : 'Challenge Arena'),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                          fontSize: 18,
                          letterSpacing: -0.3,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.mode == ChallengesSheetMode.missionsOnly
                            ? 'Complete daily targets to build your streak.'
                            : (widget.mode == ChallengesSheetMode.pvpOnly
                                ? 'Challenge friends. Stay consistent. Outlast them.'
                                : 'Challenge friends. Stay consistent. Outlast them.'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: isDark
                              ? const Color(0xFF9CA3AF)
                              : const Color(0xFF6B7280),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),

                // Close Button
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: Icon(
                    LucideIcons.x,
                    size: 20,
                    color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ),

          if (widget.mode == ChallengesSheetMode.all && _tabController != null) ...[
            const SizedBox(height: 16),

            // Segmented Tabs
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                height: 40,
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: TabBar(
                  controller: _tabController,
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerColor: Colors.transparent,
                  indicator: BoxDecoration(
                    color: isDark ? const Color(0xFF222733) : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 4,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  labelColor: isDark ? Colors.white : Colors.black87,
                  unselectedLabelColor:
                      isDark ? const Color(0xFF8E8E93) : const Color(0xFF6B7280),
                  labelStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  unselectedLabelStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                  tabs: [
                    const Tab(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(LucideIcons.swords, size: 15),
                          SizedBox(width: 6),
                          Text('1v1 Duels'),
                        ],
                      ),
                    ),
                    const Tab(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(LucideIcons.flame, size: 15),
                          SizedBox(width: 6),
                          Text('Daily Missions'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Content
          Expanded(
            child: widget.mode == ChallengesSheetMode.pvpOnly
                ? _buildPvPDuelsTab(context, isDark)
                : widget.mode == ChallengesSheetMode.missionsOnly
                    ? _buildDailyMissionsTab(context, isDark)
                    : TabBarView(
                        controller: _tabController!,
                        children: [
                          _buildPvPDuelsTab(context, isDark),
                          _buildDailyMissionsTab(context, isDark),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 1: 1v1 PvP Duels (Friend Challenges)
  // ---------------------------------------------------------------------------
  Widget _buildPvPDuelsTab(BuildContext context, bool isDark) {
    return ListenableBuilder(
      listenable: PvPChallengeService.instance,
      builder: (context, _) {
        final pvp = PvPChallengeService.instance;
        final activeChallenges = pvp.activeChallenges;
        final pendingInvites = pvp.pendingInvites;

        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          children: [
            // "Create a Challenge" Action Card
            _buildCreateChallengeBanner(context, isDark),

            const SizedBox(height: 20),

            // Active Duels Header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'ACTIVE DUELS (${activeChallenges.length})',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: isDark
                        ? const Color(0xFF8E8E93)
                        : const Color(0xFF6B7280),
                  ),
                ),
                Text(
                  'Most consistent wins',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF00D2FF).withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),

            if (activeChallenges.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.03)
                      : Colors.black.withValues(alpha: 0.02),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  child: Text(
                    'No active duels yet. Create one and invite a friend!',
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark ? const Color(0xFF8E8E93) : const Color(0xFF6B7280),
                    ),
                  ),
                ),
              )
            else
              ...activeChallenges.map((duel) => _buildDuelCard(context, duel, isDark)),

            if (pendingInvites.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                'PENDING INVITES (${pendingInvites.length})',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: isDark
                      ? const Color(0xFF8E8E93)
                      : const Color(0xFF6B7280),
                ),
              ),
              const SizedBox(height: 10),
              ...pendingInvites.map((duel) => _buildPendingInviteCard(context, duel, isDark)),
            ],

            const SizedBox(height: 30),
          ],
        );
      },
    );
  }

  Widget _buildCreateChallengeBanner(BuildContext context, bool isDark) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? [const Color(0xFF1E2638), const Color(0xFF181B24)]
              : [const Color(0xFFF0F4FF), const Color(0xFFE8EEFC)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFF3897F0).withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF3897F0).withValues(alpha: 0.12),
            blurRadius: 14,
            spreadRadius: 1,
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF00D2FF).withValues(alpha: 0.15),
                  border: Border.all(
                    color: const Color(0xFF00D2FF).withValues(alpha: 0.4),
                  ),
                ),
                child: Center(
                  child: Image.asset(
                    'assets/images/challenge_goal_icon.png',
                    width: 20,
                    height: 20,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Challenge a Friend with Link',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Pick a goal, invite a friend, and hold each other to it',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark
                            ? const Color(0xFF9CA3AF)
                            : const Color(0xFF6B7280),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 42,
            child: ElevatedButton.icon(
              onPressed: () => _showCreateChallengeDialog(context),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF3897F0),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text(
                'Challenge a Friend',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Progress for the signed-in user. Consistency challenges carry their own
  /// value; face-rating challenges derive it from scans inside their window.
  double _myProgressFor(PvPChallenge duel) {
    if (duel.metric != ChallengeMetric.faceRating) return duel.myProgress;
    return computeFaceRatingProgress(
      startedAt: duel.createdAt,
      entries: LookPhotoService.instance.allEntries,
    );
  }

  Widget _buildDuelCard(BuildContext context, PvPChallenge duel, bool isDark) {
    final double myProgress = _myProgressFor(duel);
    final bool leading = myProgress >= duel.opponentProgress;

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF181B22) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Row: Category + Challenge Length Badge
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.06)
                      : Colors.black.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  duel.category.toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                    color: isDark ? const Color(0xFFA1A1AA) : const Color(0xFF52525B),
                  ),
                ),
              ),
              // Challenge Length Badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF00D2FF).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFF00D2FF).withValues(alpha: 0.4),
                    width: 1,
                  ),
                ),
                child: Text(
                  '${duel.totalDays}-Day Challenge',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF00D2FF),
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 10),

          // Title & Description
          Text(
            duel.title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            duel.description,
            style: TextStyle(
              fontSize: 11.5,
              color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280),
            ),
          ),

          const SizedBox(height: 14),

          // Head to Head Progress Bars
          // You vs Opponent
          Row(
            children: [
              Text(
                'You (${(myProgress * 100).round()}%)',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF3897F0),
                ),
              ),
              const Spacer(),
              Text(
                '${duel.opponentName} (${(duel.opponentProgress * 100).round()}%)',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: SizedBox(
              height: 10,
              child: Stack(
                children: [
                  Container(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : Colors.black.withValues(alpha: 0.08),
                  ),
                  FractionallySizedBox(
                    widthFactor: myProgress.clamp(0.0, 1.0),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF3897F0), Color(0xFF00D2FF)],
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Footer: Status + Days Remaining + Share Link
          Row(
            children: [
              Icon(
                leading ? LucideIcons.flame : LucideIcons.zap,
                size: 14,
                color: leading ? const Color(0xFF10B981) : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
              ),
              const SizedBox(width: 5),
              Text(
                leading ? "You're in the lead!" : "Tight race! Stay consistent.",
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: leading ? const Color(0xFF10B981) : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                ),
              ),
              const Spacer(),
              Text(
                '${duel.daysRemaining} days left',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: isDark ? const Color(0xFF8E8E93) : const Color(0xFF6B7280),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPendingInviteCard(BuildContext context, PvPChallenge duel, bool isDark) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161920) : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)).withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                decoration: BoxDecoration(
                  color: (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'WAITING FOR FRIEND',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            duel.title,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.bold,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Share the challenge link with a friend so they can join and battle you!',
            style: TextStyle(
              fontSize: 11.5,
              color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () {
                    HapticFeedbackService.instance.lightImpact();
                    Clipboard.setData(ClipboardData(text: duel.shareLink));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Invite Link Copied: ${duel.shareLink}'),
                        behavior: SnackBarBehavior.floating,
                        backgroundColor: const Color(0xFF1E2638),
                        duration: const Duration(seconds: 3),
                      ),
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF3897F0),
                    side: const BorderSide(color: Color(0xFF3897F0)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: const Icon(LucideIcons.copy, size: 15),
                  label: const Text(
                    'Copy Link',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              if (kDebugMode) ...[
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: () {
                    HapticFeedbackService.instance.lightImpact();
                    PvPChallengeService.instance.simulateFriendJoined(
                      duel.id,
                      'Jordan Miller',
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Friend Jordan Miller joined your challenge! Duel active! ⚔️'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF10B981),
                    side: const BorderSide(color: Color(0xFF10B981)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Simulate Join',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
              const SizedBox(width: 8),
              IconButton(
                onPressed: () {
                  HapticFeedbackService.instance.lightImpact();
                  PvPChallengeService.instance.cancelChallenge(duel.id);
                },
                icon: const Icon(LucideIcons.trash, size: 16, color: Color(0xFFEF4444)),
                tooltip: 'Cancel Challenge',
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // CREATE CHALLENGE DIALOG
  // ---------------------------------------------------------------------------
  void _showCreateChallengeDialog(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    int selectedDays = 7;
    int selectedDisciplineIndex = 0;

    final disciplines = [
      {
        'title': '7-Day Jawline & Mewing Duel',
        'category': 'Facial Routine',
        'desc': '5 min daily mewing & jawline routine. First to skip loses.',
        'icon': LucideIcons.sparkles,
      },
      {
        'title': '10,000 Daily Steps Clash',
        'category': 'Cardio & Deficit',
        'desc': 'Hit 10k steps daily. Verified with pedometer tracking.',
        'icon': LucideIcons.footprints,
      },
      {
        'title': 'Zero Cheat Day Calorie War',
        'category': 'Nutrition',
        'desc': 'Stay within strict daily calorie target every day.',
        'icon': LucideIcons.apple,
      },
      {
        'title': '3.5L Daily Hydration Lock-in',
        'category': 'Hydration',
        'desc': 'Drink 3.5L of water daily without skipping.',
        'icon': LucideIcons.droplets,
      },
      {
        'title': '7-Day Face Rating Sprint',
        'category': 'Face Scan',
        'desc': 'Improve your face-scan rating between scans over the challenge.',
        'icon': LucideIcons.scan_face,
        'metric': ChallengeMetric.faceRating,
      },
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            return Container(
              height: MediaQuery.of(ctx).size.height * 0.82,
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF14171E) : Colors.white,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.1)
                      : Colors.black.withValues(alpha: 0.08),
                ),
              ),
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.2)
                            : Colors.black.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Create Friend Challenge',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: const Icon(LucideIcons.x, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  Expanded(
                    child: ListView(
                      children: [
                        // 1. Select Discipline
                        Text(
                          '1. SELECT CHALLENGE GOAL',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: isDark ? const Color(0xFF8E8E93) : const Color(0xFF6B7280),
                          ),
                        ),
                        const SizedBox(height: 8),
                        ...List.generate(disciplines.length, (idx) {
                          final item = disciplines[idx];
                          final isSelected = selectedDisciplineIndex == idx;
                          return GestureDetector(
                            onTap: () {
                              HapticFeedbackService.selectionClick();
                              setModalState(() => selectedDisciplineIndex = idx);
                            },
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? const Color(0xFF3897F0).withValues(alpha: 0.12)
                                    : (isDark
                                        ? Colors.white.withValues(alpha: 0.04)
                                        : Colors.black.withValues(alpha: 0.03)),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isSelected
                                      ? const Color(0xFF3897F0)
                                      : (isDark
                                          ? Colors.white.withValues(alpha: 0.08)
                                          : Colors.black.withValues(alpha: 0.06)),
                                  width: isSelected ? 1.5 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    item['icon'] as IconData,
                                    size: 18,
                                    color: isSelected
                                        ? const Color(0xFF3897F0)
                                        : (isDark ? Colors.white70 : Colors.black54),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item['title'] as String,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.bold,
                                            color: isDark ? Colors.white : Colors.black87,
                                          ),
                                        ),
                                        Text(
                                          item['desc'] as String,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: isDark
                                                ? const Color(0xFF9CA3AF)
                                                : const Color(0xFF6B7280),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (isSelected)
                                    const Icon(
                                      LucideIcons.check,
                                      size: 18,
                                      color: Color(0xFF3897F0),
                                    ),
                                ],
                              ),
                            ),
                          );
                        }),

                        const SizedBox(height: 16),

                        // 2. Duration
                        Text(
                          '2. DURATION',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: isDark ? const Color(0xFF8E8E93) : const Color(0xFF6B7280),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [3, 7, 14].map((days) {
                            final isSelected = selectedDays == days;
                            return Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  HapticFeedbackService.selectionClick();
                                  setModalState(() => selectedDays = days);
                                },
                                child: Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 4),
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  decoration: BoxDecoration(
                                    color: isSelected
                                        ? const Color(0xFF3897F0).withValues(alpha: 0.15)
                                        : (isDark
                                            ? Colors.white.withValues(alpha: 0.04)
                                            : Colors.black.withValues(alpha: 0.03)),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: isSelected
                                          ? const Color(0xFF3897F0)
                                          : (isDark
                                              ? Colors.white.withValues(alpha: 0.08)
                                              : Colors.black.withValues(alpha: 0.06)),
                                    ),
                                  ),
                                  child: Center(
                                    child: Text(
                                      '$days Days',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.bold,
                                        color: isSelected
                                            ? const Color(0xFF3897F0)
                                            : (isDark ? Colors.white : Colors.black87),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 12),

                  // Submit Button
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () {
                        HapticFeedbackService.mediumImpact();
                        final choice = disciplines[selectedDisciplineIndex];
                        final newDuel = PvPChallengeService.instance.createChallenge(
                          title: choice['title'] as String,
                          category: choice['category'] as String,
                          description: choice['desc'] as String,
                          durationDays: selectedDays,
                          metric: (choice['metric'] as ChallengeMetric?) ??
                              ChallengeMetric.consistency,
                        );
                        Navigator.of(ctx).pop();
                        _showShareInviteDialog(context, newDuel);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF3897F0),
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: Colors.grey.shade800,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Create & Generate Link',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showShareInviteDialog(BuildContext context, PvPChallenge duel) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF161922) : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              const Icon(LucideIcons.link, color: Color(0xFF3897F0), size: 20),
              const SizedBox(width: 8),
              const Text('Challenge Link Ready!'),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Send this link to your friend. When they accept, your ${duel.totalDays}-day challenge begins!',
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? const Color(0xFF9CA3AF) : const Color(0xFF6B7280),
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.05)
                      : Colors.black.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.1)
                        : Colors.black.withValues(alpha: 0.1),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        duel.shareLink,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF3897F0),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () {
                        HapticFeedbackService.instance.lightImpact();
                        Clipboard.setData(ClipboardData(text: duel.shareLink));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Copied link to clipboard!'),
                            behavior: SnackBarBehavior.floating,
                            duration: Duration(seconds: 2),
                          ),
                        );
                      },
                      child: const Icon(LucideIcons.copy, size: 16, color: Color(0xFF3897F0)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Done'),
            ),
            ElevatedButton.icon(
              onPressed: () {
                HapticFeedbackService.instance.lightImpact();
                Clipboard.setData(ClipboardData(text: duel.shareLink));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('Challenge Link Copied! Share with your friend! 🚀'),
                    behavior: SnackBarBehavior.floating,
                    backgroundColor: const Color(0xFF3897F0),
                    duration: const Duration(seconds: 3),
                  ),
                );
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF3897F0),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              icon: const Icon(LucideIcons.copy, size: 15),
              label: const Text('Copy & Share'),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // TAB 2: Daily Missions (Solo Consistency Streak)
  // ---------------------------------------------------------------------------
  Widget _buildDailyMissionsTab(BuildContext context, bool isDark) {
    return ListenableBuilder(
      listenable: ChallengeService.instance,
      builder: (context, _) {
        final service = ChallengeService.instance;
        final completed = service.completedCount;
        final total = service.totalCount;
        final allDone = completed == total && total > 0;

        return ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          children: [
            // Streak Header Card
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : Colors.black.withValues(alpha: 0.03),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.06),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    LucideIcons.flame,
                    color: DesignConstants.streakAccentColor,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${service.streakDays} Day Streak',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 14),

            // Progress Banner
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF181B22)
                    : Colors.grey.shade50,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.06),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        allDone ? 'All Missions Completed! 🎉' : '$completed of $total completed',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                          color: allDone
                              ? const Color(0xFF10B981)
                              : (isDark ? Colors.white : Colors.black87),
                        ),
                      ),
                      Text(
                        '${(service.progressRatio * 100).round()}%',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: allDone
                              ? const Color(0xFF10B981)
                              : DesignConstants.streakAccentColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: LinearProgressIndicator(
                      value: service.progressRatio,
                      minHeight: 7,
                      backgroundColor: isDark
                          ? const Color(0xFF222733)
                          : Colors.grey.shade200,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        allDone
                            ? const Color(0xFF10B981)
                            : DesignConstants.streakAccentColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            Text(
              "TODAY'S MISSIONS",
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
                color: isDark ? const Color(0xFF8E8E93) : const Color(0xFF6B7280),
              ),
            ),
            const SizedBox(height: 8),

            ...service.challenges.map((challenge) {
              final isDone = challenge.isCompleted;

              return GestureDetector(
                onTap: () {
                  HapticFeedbackService.instance.lightImpact();
                  service.toggleChallenge(challenge.id);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: isDone
                        ? (isDark
                            ? const Color(0xFF10B981).withValues(alpha: 0.08)
                            : const Color(0xFF10B981).withValues(alpha: 0.05))
                        : (isDark
                            ? const Color(0xFF161920)
                            : Colors.white),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isDone
                          ? const Color(0xFF10B981).withValues(alpha: 0.45)
                          : (isDark
                              ? Colors.white.withValues(alpha: 0.08)
                              : Colors.black.withValues(alpha: 0.06)),
                      width: isDone ? 1.2 : 1,
                    ),
                  ),
                  child: Row(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isDone
                              ? const Color(0xFF10B981)
                              : Colors.transparent,
                          border: Border.all(
                            color: isDone
                                ? const Color(0xFF10B981)
                                : (isDark
                                    ? const Color(0xFF6B7280)
                                    : const Color(0xFF9CA3AF)),
                            width: 2,
                          ),
                        ),
                        child: isDone
                            ? const Center(
                                child: Icon(
                                  LucideIcons.check,
                                  size: 16,
                                  color: Colors.white,
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              challenge.title,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.bold,
                                decoration: isDone ? TextDecoration.lineThrough : null,
                                color: isDone
                                    ? (isDark
                                        ? const Color(0xFF8E8E93)
                                        : const Color(0xFF9CA3AF))
                                    : (isDark ? Colors.white : Colors.black87),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              challenge.subtitle,
                              style: TextStyle(
                                fontSize: 11,
                                color: isDark
                                    ? const Color(0xFF8E8E93)
                                    : const Color(0xFF6B7280),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : Colors.black.withValues(alpha: 0.04),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '+${challenge.rewardXp} XP',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? const Color(0xFFE5E7EB)
                                : const Color(0xFF374151),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),

            const SizedBox(height: 20),
          ],
        );
      },
    );
  }
}
