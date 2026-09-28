// lib/features/profile/presentation/profile_screen.dart
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../domain/repositories/profile_repository.dart';
import '../domain/models/user_gender.dart';
import '../../../data/drift_database.dart' as db; // Access to Profile class
import '../../../generated/app_localizations.dart';
import '../../settings/presentation/settings_screen.dart';
import 'goals_screen.dart';
import '../../../services/profile_service.dart';
import '../../../services/unit_service.dart';
import '../../app/presentation/about_screen.dart';
import '../../app/presentation/legal_screen.dart';
import '../../../util/design_constants.dart';
import '../../../widgets/common/common.dart';
import '../../../widgets/common/bottom_content_spacer.dart';
import '../../app/presentation/widgets/glass_bottom_menu.dart';
import '../../../widgets/common/summary_card.dart';
import '../../../widgets/common/global_app_bar.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../widgets/common/app_button.dart';
import '../../../services/haptic_feedback_service.dart';
import '../../../services/razorpay_service.dart';
import '../../../services/subscription_service.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';

/// A screen for managing user-specific identity and data.
class ProfileScreen extends StatefulWidget {
  final IProfileRepository? repository;

  const ProfileScreen({super.key, this.repository});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final IProfileRepository _repository =
      widget.repository ?? context.read<IProfileRepository>();
  db.Profile? _userProfile;
  bool _isLoading = true;

  bool _shouldReloadAfterSettings(bool? result) {
    return result == true || (result == null && Platform.isIOS);
  }

  @override
  void initState() {
    super.initState();
    _loadProfileData();
    SubscriptionService.instance.init();
    SubscriptionService.instance.addListener(_onSubscriptionChanged);
    RazorpayService.instance.init(
      onSuccess: _handleRazorpaySuccess,
      onFailure: _handleRazorpayFailure,
      onExternalWallet: _handleRazorpayWallet,
    );
  }

  void _onSubscriptionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    SubscriptionService.instance.removeListener(_onSubscriptionChanged);
    super.dispose();
  }

  Future<void> _loadProfileData() async {
    try {
      final profileMap = await _repository.getUserProfile();
      // Map back to a Profile object or similar if available, or just mock one.
      // Wait, what does `getUserProfile` return in DatabaseHelper?
      // Let's check: in DatabaseHelper, `getUserProfile()` query returns a Drift `Profile?` object!
      // But in our ProfileRepository:
      // `Future<Map<String, dynamic>?> getUserProfile()` -> wait, did we define `Future<Map<String, dynamic>?>`?
      // Ah! DatabaseHelper's `getUserProfile()` actually returns `Future<db.Profile?>`. Let's check!
      // Let's see: yes, since they are in drift_database.dart, let's keep it as `db.Profile?` in `ProfileRepository`.
      // Let's make sure our `ProfileRepository` is updated to correctly match the return types of DatabaseHelper!
      // Actually, we can define `getUserProfile` as returning `Future<db.Profile?>`. Let's check!
      // Yes, DatabaseHelper has:
      // `Future<db.Profile?> getUserProfile() async { ... }`
      // and `Future<void> saveUserProfile({ required String username, required DateTime? birthday, required int? height, required String? gender })`
      // Wait! The call to `saveUserProfile` in `profile_screen.dart` was:
      // `await DatabaseHelper.instance.saveUserProfile(name: nameCtrl.text.trim(), ...)`
      // Let's update `ProfileRepository` to delegate exactly to DatabaseHelper.
      // Let's write `profile_screen.dart` delegating correctly.

      if (mounted) {
        setState(() {
          // Since we can query it directly:
          _userProfile = profileMap;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('ProfileScreen: failed to load profile data: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _calculateAge(DateTime? birthday) {
    if (birthday == null) return '';
    final now = DateTime.now();
    int age = now.year - birthday.year;
    if (now.month < birthday.month ||
        (now.month == birthday.month && now.day < birthday.day)) {
      age--;
    }
    return AppLocalizations.of(context)!.yearsOld(age);
  }

  Future<void> _showEditProfileDialog() async {
    final l10n = AppLocalizations.of(context)!;
    final unitService = context.read<UnitService>();

    final nameCtrl = TextEditingController(text: _userProfile?.username ?? '');
    DateTime? selectedDate = _userProfile?.birthday;
    String? selectedGender = _userProfile?.gender ?? 'male';
    final heightCtrl = TextEditingController(
      text: _userProfile?.height == null
          ? ''
          : unitService
              .convertDisplayValue(
                _userProfile!.height!.toDouble(),
                UnitDimension.height,
              )
              .toStringAsFixed(1)
              .replaceAll('.0', ''),
    );

    await showGlassBottomMenu(
      context: context,
      title: l10n.profileEdit,
      contentBuilder: (ctx, close) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final dateText = selectedDate == null
                ? l10n.selectBirthday
                : DateFormat.yMMMd(
                    Localizations.localeOf(context).toString(),
                  ).format(selectedDate!);

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: InputDecoration(
                    labelText: l10n.onboardingNameLabel,
                    prefixIcon: const Icon(LucideIcons.user),
                    border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(DesignConstants.borderRadiusM),
                    ),
                  ),
                ),
                const SizedBox(height: DesignConstants.spacingM),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () async {
                          final picked = await showAdaptiveDatePicker(
                            context: context,
                            initialDate: selectedDate ?? DateTime(2000),
                            firstDate: DateTime(1900),
                            lastDate: DateTime.now(),
                          );
                          if (picked != null) {
                            setModalState(() => selectedDate = picked);
                          }
                        },
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: l10n.onboardingDobLabel,
                            prefixIcon: const Icon(LucideIcons.cake),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                  DesignConstants.borderRadiusM),
                            ),
                          ),
                          child: Text(
                            dateText,
                            style: const TextStyle(fontSize: 14),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: DesignConstants.spacingM),
                    Expanded(
                      child: PlatformAdaptiveDropdownFormField<String>(
                        initialValue: selectedGender,
                        decoration: InputDecoration(
                          labelText: l10n.onboardingGenderLabel,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                                DesignConstants.borderRadiusM),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: DesignConstants.spacingL,
                          ),
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'male',
                            child: Text(l10n.genderMale),
                          ),
                          DropdownMenuItem(
                            value: 'female',
                            child: Text(l10n.genderFemale),
                          ),
                          DropdownMenuItem(
                            value: 'diverse',
                            child: Text(l10n.genderDiverse),
                          ),
                        ],
                        onChanged: (val) =>
                            setModalState(() => selectedGender = val),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: DesignConstants.spacingXL),
                Row(
                  children: [
                    Expanded(
                      child: AppButton.secondary(
                        onPressed: () {
                          close();
                          Navigator.of(ctx).pop();
                        },
                        label: l10n.cancel,
                        tooltip: l10n.cancel,
                      ),
                    ),
                    const SizedBox(width: DesignConstants.spacingM),
                    Expanded(
                      child: AppButton.primary(
                        onPressed: () async {
                          final parsedHeight = double.tryParse(
                            heightCtrl.text.replaceAll(',', '.'),
                          );
                          final heightMetric = parsedHeight == null
                              ? null
                              : unitService
                                  .convertToMetric(
                                    parsedHeight,
                                    UnitDimension.height,
                                  )
                                  .round();

                          final profileService = context.read<ProfileService>();
                          await _repository.saveUserProfile(
                            name: nameCtrl.text.trim(),
                            birthday: selectedDate,
                            height: heightMetric,
                            gender: selectedGender,
                          );
                          profileService.updateUserName(nameCtrl.text.trim());
                          if (selectedGender != null) {
                            await profileService.updateGender(
                              UserGender.fromString(selectedGender),
                              _repository,
                            );
                          }

                          if (!ctx.mounted) return;
                          close();
                          Navigator.of(ctx).pop();
                          _loadProfileData();
                        },
                        label: l10n.save,
                        tooltip: l10n.save,
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final profileService = Provider.of<ProfileService>(context);
    final theme = Theme.of(context);
    final double topPadding =
        MediaQuery.of(context).padding.top + kToolbarHeight;

    final String displayName = _userProfile?.username?.isNotEmpty == true
        ? _userProfile!.username!
        : 'Dein Name';

    final String ageString = _calculateAge(_userProfile?.birthday);

    String genderString = '';
    if (_userProfile?.gender == 'male') {
      genderString = l10n.genderMale;
    } else if (_userProfile?.gender == 'female') {
      genderString = l10n.genderFemale;
    } else if (_userProfile?.gender == 'diverse') {
      genderString = l10n.genderDiverse;
    }

    final String subline = [
      ageString,
      genderString,
    ].where((s) => s.isNotEmpty).join(' • ');

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlobalAppBar(title: l10n.profileScreenTitle),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: DesignConstants.cardPadding.copyWith(
                top: DesignConstants.cardPadding.top + topPadding,
              ),
              children: [
                SummaryCard(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: _showEditProfileDialog,
                    child: Padding(
                      padding: const EdgeInsets.all(DesignConstants.spacingL),
                      child: Row(
                        children: [
                          GestureDetector(
                            onTap: () async {
                              await profileService.pickAndSaveProfileImage();
                            },
                            child: Stack(
                              children: [
                                CircleAvatar(
                                  key: ValueKey(
                                    '${profileService.profileImagePath ?? ''}${profileService.cacheBuster}',
                                  ),
                                  radius: 40,
                                  backgroundColor: theme.colorScheme.primary
                                      .withValues(alpha: 0.1),
                                  backgroundImage:
                                      profileService.profileImagePath != null
                                          ? FileImage(
                                              File(
                                                profileService
                                                    .profileImagePath!,
                                              ),
                                            )
                                          : null,
                                  child: profileService.profileImagePath == null
                                      ? Icon(
                                          LucideIcons.user,
                                          size: 40,
                                          color: theme.colorScheme.primary,
                                        )
                                      : null,
                                ),
                                Positioned(
                                  bottom: 0,
                                  right: 0,
                                  child: Container(
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.primary,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: theme.cardColor,
                                        width: 2,
                                      ),
                                    ),
                                    child: const Icon(
                                      LucideIcons.camera,
                                      size: 12,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 20),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  displayName,
                                  style: theme.textTheme.headlineSmall
                                      ?.copyWith(fontWeight: FontWeight.bold),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(
                                    height: DesignConstants.spacingXS),
                                if (subline.isNotEmpty)
                                  Text(
                                    subline,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  )
                                else
                                  Text(
                                    l10n.profileTapToSetUp,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: theme.colorScheme.primary,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Icon(
                            LucideIcons.pencil,
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (profileService.profileImagePath != null)
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () async {
                        await profileService.deleteProfileImage();
                      },
                      child: Text(l10n.delete_profile_picture_button),
                    ),
                  ),
                _buildNavigationCard(
                  icon: LucideIcons.settings,
                  title: l10n.settingsTitle,
                  subtitle: l10n.settingsDescription,
                  onTap: () async {
                    final result = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (context) => const SettingsScreen(),
                      ),
                    );
                    if (_shouldReloadAfterSettings(result) && mounted) {
                      _loadProfileData();
                    }
                  },
                ),
                _buildNavigationCard(
                  icon: LucideIcons.flag,
                  title: l10n.my_goals,
                  subtitle: l10n.my_goals_description,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) =>
                            GoalsScreen(repository: _repository),
                      ),
                    );
                  },
                ),
                _buildSubscriptionCard(),
                const SizedBox(height: DesignConstants.spacingM),
                AppLinkRow(
                  title: l10n.about_train_libre,
                  subtitle: l10n.app_version,
                  padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 8.0),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => const AboutScreen(),
                      ),
                    );
                  },
                ),
                AppLinkRow(
                  title: l10n.legal_section,
                  subtitle: '${l10n.legal_notice} & ${l10n.privacy_policy}',
                  padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 8.0),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (context) => const LegalScreen(),
                      ),
                    );
                  },
                ),
                const BottomContentSpacer(),
              ],
            ),
    );
  }

  Widget _buildSubscriptionCard() {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final sub = SubscriptionService.instance;

    String subtitleText;
    String trailingText = 'Start Trial';
    IconData trailingIcon = LucideIcons.chevron_right;

    switch (sub.status) {
      case SubscriptionStatus.trialing:
        subtitleText =
            '3-Day Free Trial active • ${sub.trialDaysRemaining} days left';
        trailingText = 'Active';
        trailingIcon = LucideIcons.circle_check;
        break;
      case SubscriptionStatus.active:
        subtitleText = 'Startmaxing Pro active • ₹499/month';
        trailingText = 'Active';
        trailingIcon = LucideIcons.circle_check;
        break;
      case SubscriptionStatus.cancelled:
        subtitleText = 'Cancelled • Access until ${sub.formatExpiryDate()}';
        trailingText = 'Manage';
        break;
      case SubscriptionStatus.expired:
        subtitleText = 'Subscription expired • Renew Pro';
        trailingText = 'Renew';
        break;
      case SubscriptionStatus.failedPayment:
        subtitleText = 'Payment issue • Tap to update';
        trailingText = 'Fix';
        break;
      case SubscriptionStatus.none:
        subtitleText = '3-Day Free Trial • ₹499/mo after';
        trailingText = 'Start Trial';
        break;
    }

    return SummaryCard(
      child: ListTile(
        contentPadding: DesignConstants.screenPadding,
        leading: Icon(
          LucideIcons.sparkles,
          size: 36,
          color: primary,
        ),
        title: const Text(
          'Startmaxing Pro',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(subtitleText),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              trailingText,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: primary,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              trailingIcon,
              size: 18,
              color: primary,
            ),
          ],
        ),
        onTap: _showSubscriptionSheet,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24.0),
        ),
      ),
    );
  }

  void _showSubscriptionSheet() {
    HapticFeedbackService.instance.lightImpact();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final sub = SubscriptionService.instance;

    showGlassBottomMenu(
      context: context,
      title: 'Startmaxing Pro',
      contentBuilder: (ctx, close) {
        final isPro = sub.isProActive;
        final isTrialing = sub.isTrialing;
        final isCancelled = sub.status == SubscriptionStatus.cancelled;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 8.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Offer & Pricing Header Box
              Container(
                padding: const EdgeInsets.all(DesignConstants.spacingM),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.08),
                  borderRadius:
                      BorderRadius.circular(DesignConstants.borderRadiusM),
                  border: Border.all(color: primary.withValues(alpha: 0.2)),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: primary,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Text(
                            '3-Day Free Trial',
                            style: TextStyle(
                              color: Colors.black,
                              fontWeight: FontWeight.w800,
                              fontSize: 12,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '₹499/month after trial',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isTrialing
                          ? 'Your 3-day trial is currently active until ${sub.formatExpiryDate()}.'
                          : isCancelled
                              ? 'Your subscription is cancelled. Pro access remains active until ${sub.formatExpiryDate()}.'
                              : 'Unlock your full aesthetic and physical potential with Startmaxing Pro.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark ? Colors.white70 : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: DesignConstants.spacingM),

              // Pro Features
              _buildProFeatureRow(
                icon: LucideIcons.scan_face,
                title: 'Unlimited Face Scans',
                subtitle: 'Deep 3-angle biometrics, symmetry & PSL ratings',
                theme: theme,
              ),
              const SizedBox(height: DesignConstants.spacingS),
              _buildProFeatureRow(
                icon: LucideIcons.utensils,
                title: 'AI Instant Meal Analysis',
                subtitle: 'Instant macro breakdowns & smart calorie suggestions',
                theme: theme,
              ),
              const SizedBox(height: DesignConstants.spacingS),
              // "Full Aesthetic Breakdown / Potential analysis" described a
              // "Potential" rating the app no longer computes, and promised an
              // aesthetic assessment it does not make. The row now names what the
              // scan actually delivers.
              _buildProFeatureRow(
                icon: LucideIcons.sparkles,
                title: 'Face Scan Proportion Breakdown',
                subtitle:
                    'Landmark-measured proportions, each number traced to its source',
                theme: theme,
              ),
              const SizedBox(height: DesignConstants.spacingL),

              // Action CTA Button
              if (!isPro) ...[
                AppButton.primary(
                  label: 'Start Free Trial',
                  semanticsLabel: 'Start 3-Day Free Trial for Startmaxing Pro',
                  onPressed: () => _startFreeTrial(close),
                ),
                const SizedBox(height: DesignConstants.spacingS),
                Center(
                  child: Text(
                    '₹499/month after the 3-day trial • Cancel anytime',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isDark ? Colors.white70 : Colors.black54,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ] else if (isCancelled) ...[
                AppButton.primary(
                  label: 'Re-activate Pro',
                  semanticsLabel: 'Re-activate Startmaxing Pro subscription',
                  onPressed: () => _startFreeTrial(close),
                ),
                const SizedBox(height: DesignConstants.spacingS),
                Center(
                  child: Text(
                    'Full Pro access active until ${sub.formatExpiryDate()}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ),
              ] else ...[
                AppButton.secondary(
                  label: 'Cancel Subscription',
                  tooltip: 'Cancel recurring Startmaxing Pro subscription',
                  onPressed: () => _confirmCancelSubscription(close),
                ),
                const SizedBox(height: DesignConstants.spacingS),
                Center(
                  child: Text(
                    isTrialing
                        ? 'Cancel anytime before your 3-day trial ends to avoid being charged.'
                        : 'Cancel anytime. Pro access remains until your billing period ends.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: isDark ? Colors.white70 : Colors.black54,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: DesignConstants.spacingM),

              // Footer: Restore Purchase • Terms of Service • Privacy Policy
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: () => _restorePurchase(close),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      'Restore Purchase',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark ? Colors.white60 : Colors.black54,
                        decoration: TextDecoration.underline,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  Text(
                    ' • ',
                    style: TextStyle(
                      color: isDark ? Colors.white38 : Colors.black38,
                      fontSize: 11,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      close();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (context) => const LegalScreen()),
                      );
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      'Terms of Service',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark ? Colors.white60 : Colors.black54,
                        decoration: TextDecoration.underline,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  Text(
                    ' • ',
                    style: TextStyle(
                      color: isDark ? Colors.white38 : Colors.black38,
                      fontSize: 11,
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      close();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (context) => const LegalScreen()),
                      );
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      'Privacy Policy',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: isDark ? Colors.white60 : Colors.black54,
                        decoration: TextDecoration.underline,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _startFreeTrial(VoidCallback closeSheet) async {
    closeSheet();
    try {
      // Only the profile's own username is passed through. The checkout
      // prefill used to carry a made-up email and phone number
      // ('user@startmaxing.app' / '9999999999'), which showed the user someone
      // else's contact details in the Razorpay sheet. The local profile has no
      // email or phone column, so there is no real value to send — leave them
      // unset and let Razorpay collect them from the user directly.
      await SubscriptionService.instance.startFreeTrial(
        userName: _userProfile?.username,
      );
    } on SubscriptionUnavailableException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(e.message),
        ),
      );
      return;
    }
    if (!mounted) return;
    if (SubscriptionService.instance.isProActive) {
      HapticFeedbackService.instance.confirmationFeedback();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF8B5CF6),
          behavior: SnackBarBehavior.floating,
          content: Row(
            children: [
              Icon(LucideIcons.circle_check, color: Colors.white, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  '3-Day Free Trial activated! Welcome to Startmaxing Pro.',
                  style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    }
  }

  Future<void> _restorePurchase(VoidCallback closeSheet) async {
    closeSheet();
    HapticFeedbackService.instance.lightImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Checking previous purchases...'),
        duration: Duration(seconds: 2),
      ),
    );

    final restored = await SubscriptionService.instance.restorePurchase();
    if (!mounted) return;

    if (restored) {
      HapticFeedbackService.instance.confirmationFeedback();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF10B981),
          behavior: SnackBarBehavior.floating,
          content: Text('Startmaxing Pro restored successfully!'),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('No active Startmaxing Pro subscription found.'),
        ),
      );
    }
  }

  Future<void> _confirmCancelSubscription(VoidCallback closeSheet) async {
    final sub = SubscriptionService.instance;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Subscription?'),
        content: Text(
          'Your Pro access will remain active until ${sub.formatExpiryDate()}. After that date, you will not be charged again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep Pro'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Cancel Subscription'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      closeSheet();
      final cancelled = await SubscriptionService.instance.cancelSubscription();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            cancelled
                ? 'Subscription cancelled. Access remains until the end of the period.'
                : SubscriptionService.instance.lastError ??
                    'Could not cancel the subscription. Please try again.',
          ),
        ),
      );
    }
  }

  void _handleRazorpaySuccess(PaymentSuccessResponse response) async {
    if (!mounted) return;
    HapticFeedbackService.instance.confirmationFeedback();
    await SubscriptionService.instance.handlePaymentSuccess(response);
    if (!mounted) return;

    // Entitlement is taken from verified server state, so report what actually
    // happened rather than assuming activation from the checkout callback.
    final active = SubscriptionService.instance.isProActive;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor:
            active ? const Color(0xFF10B981) : const Color(0xFF262936),
        behavior: SnackBarBehavior.floating,
        content: Row(
          children: [
            Icon(
              active ? LucideIcons.circle_check : LucideIcons.info,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                active
                    ? 'Startmaxing Pro activated! Welcome aboard.'
                    : SubscriptionService.instance.lastError ??
                        'Confirming your payment with the provider…',
                style: const TextStyle(
                    fontWeight: FontWeight.bold, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _handleRazorpayFailure(PaymentFailureResponse response) {
    if (!mounted) return;
    HapticFeedbackService.instance.lightImpact();
    SubscriptionService.instance.handlePaymentFailure(response);

    final isCancelled = response.code == Razorpay.PAYMENT_CANCELLED;
    final message = isCancelled
        ? 'Trial setup cancelled'
        : 'Payment authorization failed (${response.code}). Please try again.';

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor:
            isCancelled ? const Color(0xFF374151) : const Color(0xFFEF4444),
        behavior: SnackBarBehavior.floating,
        content: Row(
          children: [
            Icon(
              isCancelled ? LucideIcons.info : LucideIcons.triangle_alert,
              color: Colors.white,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _handleRazorpayWallet(ExternalWalletResponse response) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Selected external wallet: ${response.walletName ?? ''}'),
      ),
    );
  }

  Widget _buildProFeatureRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required ThemeData theme,
  }) {
    final primary = theme.colorScheme.primary;
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 18, color: primary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNavigationCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return SummaryCard(
      child: ListTile(
        contentPadding: DesignConstants.screenPadding,
        leading: Icon(
          icon,
          size: 36,
          color: Theme.of(context).colorScheme.primary,
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(subtitle),
        trailing: const Icon(LucideIcons.chevron_right),
        onTap: onTap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24.0),
        ),
      ),
    );
  }
}
