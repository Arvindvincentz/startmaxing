import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import '../../../services/haptic_feedback_service.dart';
import '../../../services/razorpay_service.dart';
import '../../../services/subscription_service.dart';
import '../../profile/presentation/widgets/subscription_paywall_sheet.dart';
import '../../looksmaxing/presentation/facial_exercises_screen.dart';
import '../../looksmaxing/presentation/psl_rating_detail_screen.dart';
import '../../looksmaxing/presentation/simulation_lab_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../../services/ai/lookmaxxing_ai.dart';
import '../../../services/ai/coach_context_builder.dart';

/// The dedicated Coach tab screen displaying personalized aesthetic guidance,
/// AI consultation, and deep-dive modules for facial harmony, muscle, leanness,
/// skin health, and jawline posture.
class CoachScreen extends StatefulWidget {
  const CoachScreen({super.key});

  @override
  State<CoachScreen> createState() => _CoachScreenState();
}

class _CoachScreenState extends State<CoachScreen> {

  @override
  void initState() {
    super.initState();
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

  void _handleRazorpaySuccess(PaymentSuccessResponse response) async {
    if (!mounted) return;
    HapticFeedbackService.instance.confirmationFeedback();
    await SubscriptionService.instance.handlePaymentSuccess(response);
    if (!mounted) return;
    // Activation depends on verified server state, not on the callback alone.
    final active = SubscriptionService.instance.isProActive;
    final isTrial = SubscriptionService.instance.isTrialing;
    final msg = active
        ? (isTrial
            ? '3-Day Free Trial activated! Welcome to Startmaxing Pro.'
            : 'Startmaxing Pro activated! Welcome aboard.')
        : (SubscriptionService.instance.lastError ??
            'Confirming your payment with the provider…');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: active
            ? const Color(0xFF1E222D)
            : const Color(0xFF262936),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        ),
        content: Row(
          children: [
            Icon(
              active ? LucideIcons.circle_check : LucideIcons.info,
              color: const Color(0xFFE2E8F0),
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                msg,
                style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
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
        backgroundColor: isCancelled ? const Color(0xFF262936) : const Color(0xFFEF4444),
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
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header: "Your coach" + Settings Icon
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Your coach',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.5,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      LucideIcons.settings,
                      color: Color(0xFF9EA3AE),
                      size: 24,
                    ),
                    tooltip: 'Settings',
                    onPressed: () {
                      HapticFeedbackService.instance.lightImpact();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const SettingsScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Featured Card: "Ask me anything"
              _buildAskMeAnythingCard(context),

              const SizedBox(height: 28),

              // Section Title: "Learn how to..."
              const Text(
                'Learn how to...',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 14),

              // 5 Guide Cards
              _buildGuideCard(
                title: 'Improve your overall look',
                subtitle: 'Full Aesthetic Presentation',
                gradientColors: const [
                  Color(0xFF262A36),
                  Color(0xFF181B23),
                ],
                iconWidget: const Icon(
                  LucideIcons.flame,
                  color: Color(0xFFE2E8F0),
                  size: 22,
                ),
                onTap: () => _showOverallImprovementModal(context),
              ),
              const SizedBox(height: 12),

              _buildGuideCard(
                title: 'Gain more muscle',
                subtitle: 'Neck & Upper Frame',
                gradientColors: const [
                  Color(0xFF262A36),
                  Color(0xFF181B23),
                ],
                iconWidget: const Icon(
                  LucideIcons.dumbbell,
                  color: Color(0xFFE2E8F0),
                  size: 22,
                ),
                onTap: () => _showMuscleGainModal(context),
              ),
              const SizedBox(height: 12),

              _buildGuideCard(
                title: 'Lose body fat',
                subtitle: 'Facial Leanness & Definition',
                gradientColors: const [
                  Color(0xFF262A36),
                  Color(0xFF181B23),
                ],
                iconWidget: const Icon(
                  LucideIcons.activity,
                  color: Color(0xFFE2E8F0),
                  size: 22,
                ),
                onTap: () => _showLoseBodyFatModal(context),
              ),
              const SizedBox(height: 12),

              _buildGuideCard(
                title: 'Get clear skin',
                subtitle: 'Dermal Texture & Glow',
                gradientColors: const [
                  Color(0xFF262A36),
                  Color(0xFF181B23),
                ],
                iconWidget: const Icon(
                  LucideIcons.droplets,
                  color: Color(0xFFE2E8F0),
                  size: 22,
                ),
                onTap: () => _showClearSkinModal(context),
              ),
              const SizedBox(height: 12),

              _buildGuideCard(
                title: 'Sharpen your jawline',
                subtitle: 'Mandibular Tone & Posture',
                gradientColors: const [
                  Color(0xFF262A36),
                  Color(0xFF181B23),
                ],
                iconWidget: const Icon(
                  LucideIcons.scan_face,
                  color: Color(0xFFE2E8F0),
                  size: 22,
                ),
                onTap: () => _showJawlineModal(context),
              ),

              // Bottom spacing for elevated floating bar
              const SizedBox(height: 130),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAskMeAnythingCard(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () async {
          HapticFeedbackService.instance.lightImpact();
          if (!SubscriptionService.instance.isProActive) {
            final unlocked = await showStartmaxingProPaywall(
              context,
              featureName: 'AI Coach Consultation',
            );
            if (!unlocked && !SubscriptionService.instance.isProActive) return;
          }
          if (context.mounted) {
            _showAskMeAnythingModal(context);
          }
        },
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          decoration: BoxDecoration(
            color: const Color(0xFF13151D),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.08),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              // Dark aesthetic icon container
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: const Color(0xFF1E222D),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.10),
                    width: 1,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: const Center(
                  child: Icon(
                    LucideIcons.message_square,
                    color: Color(0xFFE2E8F0),
                    size: 22,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Ask me anything',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Guidance from your logged profile & scan data',
                      style: TextStyle(
                        fontSize: 13,
                        color: Color(0xFF9EA3AE),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                LucideIcons.chevron_right,
                color: Color(0xFF6B7280),
                size: 22,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGuideCard({
    required String title,
    required String subtitle,
    required List<Color> gradientColors,
    required Widget iconWidget,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          HapticFeedbackService.instance.lightImpact();
          onTap();
        },
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            color: const Color(0xFF13151D),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.06),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                    width: 1,
                  ),
                  gradient: LinearGradient(
                    colors: gradientColors,
                    begin: Alignment.bottomLeft,
                    end: Alignment.topRight,
                  ),
                ),
                child: Center(child: iconWidget),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF8E95A5),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(
                LucideIcons.chevron_right,
                color: Color(0xFF6B7280),
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- Modal Sheets for Coach Actions ---

  // --- Interactive AI Chatbot Sheets for Coach Guides & AMA ---

  void _showAskMeAnythingModal(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (modalCtx) => const _CoachTopicChatSheet(
        title: 'Aesthetic Coach',
        subtitle: 'Guidance from your logged profile & scans',
        icon: LucideIcons.sparkles,
        topicTag: 'General Consultation',
        initialMessage:
            'Hey! I am your personal Aesthetic & Performance Coach. Ask me anything about facial harmony, jawline definition, skincare, posture, or training! (Answers come from a fixed library of protocols based on the profile and scan data you have logged.)',
        suggestedQuestions: [
          'How do I define my jawline faster?',
          'How to reduce facial water retention?',
          'What exercises widen the neck?',
          'How to improve dermal texture & glow?',
          'Proper tongue posture (mewing) technique',
        ],
      ),
    );
  }

  void _showOverallImprovementModal(BuildContext context) async {
    HapticFeedbackService.instance.lightImpact();
    if (!SubscriptionService.instance.isProActive) {
      final unlocked = await showStartmaxingProPaywall(
        context,
        featureName: 'Overall Aesthetic Coach',
      );
      if (!unlocked && !SubscriptionService.instance.isProActive) return;
    }
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CoachTopicChatSheet(
        title: 'Overall Aesthetic Coach',
        subtitle: 'Facial Harmony, Dimorphism & Symmetry',
        icon: LucideIcons.flame,
        topicTag: 'Overall Aesthetic',
        initialMessage:
            "Hey! I am your Overall Aesthetic Coach. Let's optimize your facial symmetry, dimorphism, and holistic presentation using your real telemetry. What would you like to explore?",
        suggestedQuestions: const [
          'How can I improve my facial symmetry?',
          'What body fat % unveils cheek hollows?',
          'How do neck and jawline ratios interact?',
          'What daily habits have the highest impact?',
        ],
        keyPoints: const [
          'Facial Dimorphism & Bone Structure: Bone remodeling through optimal body leanness and posture creates pronounced facial angles.',
          'Symmetry & Eye Canthal Tilt: Soft tissue health and bilateral chewing balance orbital support.',
          'Neck-to-Head Ratio: A developed neck (16-17.5 inches) frames the jaw and creates visual authority.',
          'Low Adiposity: Under 12% body fat unveils natural cheek hollows and gonial prominence.',
        ],
        actionLinks: [
          _CoachActionLink(
            label: 'Launch Facial Simulator',
            icon: LucideIcons.scan,
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SimulationLabScreen()),
              );
            },
          ),
          _CoachActionLink(
            label: 'PSL Rating Breakdown',
            icon: LucideIcons.chart_pie,
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const PslRatingDetailScreen()),
              );
            },
          ),
        ],
      ),
    );
  }

  void _showMuscleGainModal(BuildContext context) async {
    HapticFeedbackService.instance.lightImpact();
    if (!SubscriptionService.instance.isProActive) {
      final unlocked = await showStartmaxingProPaywall(
        context,
        featureName: 'Muscle & Frame Coach',
      );
      if (!unlocked && !SubscriptionService.instance.isProActive) return;
    }
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CoachTopicChatSheet(
        title: 'Muscle & Frame Coach',
        subtitle: 'Neck Hypertrophy & Cervical Posture',
        icon: LucideIcons.dumbbell,
        topicTag: 'Muscle & Frame',
        initialMessage:
            "Welcome! I'm your Musculoskeletal & Frame Coach. A thick, developed neck (16-17.5 in) directly frames your jaw and enhances facial dimorphism. Ask me about neck hypertrophy, progressive overload, and clavicle widening.",
        suggestedQuestions: [
          'What exercises best target the SCM muscles?',
          'How often should I train my neck safely?',
          'How do wide shoulders affect facial proportions?',
          'What rep range is optimal for neck curl hypertrophy?',
        ],
        keyPoints: [
          'Sternocleidomastoid (SCM): Direct neck curls target the front flexors, tightening lower jaw skin.',
          'Splenius & Trapezius: Neck extensions and heavy barbell shrugs broaden the cervical profile.',
          'Lateral Deltoids & Clavicle Width: High-volume lateral raises widen the shoulder base to enhance V-taper ratios.',
          'Frequency: Train neck 2-3x weekly with progressive overload (15-25 rep range for safety).',
        ],
      ),
    );
  }

  void _showLoseBodyFatModal(BuildContext context) async {
    HapticFeedbackService.instance.lightImpact();
    if (!SubscriptionService.instance.isProActive) {
      final unlocked = await showStartmaxingProPaywall(
        context,
        featureName: 'Facial Leanness Coach',
      );
      if (!unlocked && !SubscriptionService.instance.isProActive) return;
    }
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CoachTopicChatSheet(
        title: 'Facial Leanness Coach',
        subtitle: 'Chiseled Cheek Hollows & Jaw Definition',
        icon: LucideIcons.activity,
        topicTag: 'Facial Leanness',
        initialMessage:
            "Hello! I am your Facial Leanness Coach. Dropping facial adiposity and minimizing subcutaneous water retention unveils bone structure and gonial angles. How can I assist your cutting protocol?",
        suggestedQuestions: [
          'How do I lose stubborn facial water retention?',
          'What sodium-to-potassium ratio prevents face bloat?',
          'How long does it take to see cheek hollows?',
          'Will high-protein deficit preserve facial muscle tone?',
        ],
        keyPoints: [
          'Caloric Deficit: A sustainable 300-500 kcal deficit targets visceral and buccal adipose stores.',
          'Sodium & Fluid Balance: Excess sodium causes extracellular water retention, blurring cheekbones. Target 2,000mg sodium and 3.5L water daily.',
          'Potassium Rich Foods: Spinach, avocados, and coconut water flush excess subcutaneous water retention.',
          'Cardio & NEAT: Daily 10,000 steps increase lymphatic drainage across the jaw and cervical lymph nodes.',
        ],
      ),
    );
  }

  void _showClearSkinModal(BuildContext context) async {
    HapticFeedbackService.instance.lightImpact();
    if (!SubscriptionService.instance.isProActive) {
      final unlocked = await showStartmaxingProPaywall(
        context,
        featureName: 'Dermal Health Coach',
      );
      if (!unlocked && !SubscriptionService.instance.isProActive) return;
    }
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CoachTopicChatSheet(
        title: 'Dermal Health & Texture Coach',
        subtitle: 'Collagen Synthesis & Lipid Barrier Care',
        icon: LucideIcons.droplets,
        topicTag: 'Dermal Health',
        initialMessage:
            "Hey there! I am your Dermal Health Coach. Radiant skin texture and low inflammation maximize facial attraction. Let me guide your skincare actives, barrier repair, and collagen protocols.",
        suggestedQuestions: [
          'How do I incorporate retinoids without irritation?',
          'What routine eliminates micro-comedones and texture?',
          'Which actives brighten dark under-eye circles?',
          'How does hydration and sleep affect skin elasticity?',
        ],
        keyPoints: [
          'Daily Double Cleansing: Removes sebum and environmental pollutants without compromising the lipid barrier.',
          'Retinoids: Speeds up cellular turnover, eliminates micro-comedones, and stimulates collagen synthesis.',
          'Niacinamide + Zinc: Regulates sebum secretion and minimizes enlarged pores.',
          'Broad-Spectrum SPF 50+: Prevents photo-aging, hyperpigmentation, and elastin breakdown.',
        ],
      ),
    );
  }

  void _showJawlineModal(BuildContext context) async {
    HapticFeedbackService.instance.lightImpact();
    if (!SubscriptionService.instance.isProActive) {
      final unlocked = await showStartmaxingProPaywall(
        context,
        featureName: 'Jawline & Posture Coach',
      );
      if (!unlocked && !SubscriptionService.instance.isProActive) return;
    }
    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CoachTopicChatSheet(
        title: 'Jawline & Posture Coach',
        subtitle: 'Mandibular Tone & Orthotropics',
        icon: LucideIcons.scan_face,
        topicTag: 'Jawline & Posture',
        initialMessage:
            "Welcome! I'm your Jawline & Orthotropic Posture Coach. Proper tongue posture (mewing), masseter tone, and chin tucks tighten submental tissues. Ask me anything about jawline remodeling and mandibular projection.",
        suggestedQuestions: const [
          'How do I engage the posterior third of my tongue?',
          'Can chewing mastic gum widen the jaw angles?',
          'How do chin tucks fix forward head posture?',
          'What exercises eliminate double chin / submental fat?',
        ],
        keyPoints: const [
          'Tongue Posture (Orthotropics): Resting the entire tongue on the palate exerts upward force on the maxilla.',
          'Masseter Tone: Controlled mastication and chewing resistance exercises thicken jaw angle breadth.',
          'Chin Tucks: Neutralizes forward head posture, instantly elevating the hyoid bone and submental profile.',
          'Nasal Breathing: Prevents vertical facial growth and deepens mandibular angle projection.',
        ],
        actionLinks: [
          _CoachActionLink(
            label: 'Open Facial & Jaw Exercises',
            icon: LucideIcons.activity,
            onTap: () {
              Navigator.of(context).pop();
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const FacialExercisesScreen()),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CoachActionLink {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _CoachActionLink({
    required this.label,
    required this.icon,
    required this.onTap,
  });
}

/// Interactive modal sheet for AI Coach consultations across topics.
class _CoachTopicChatSheet extends StatefulWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final String topicTag;
  final String initialMessage;
  final List<String> suggestedQuestions;
  final List<String> keyPoints;
  final List<_CoachActionLink> actionLinks;

  const _CoachTopicChatSheet({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.topicTag,
    required this.initialMessage,
    required this.suggestedQuestions,
    this.keyPoints = const [],
    this.actionLinks = const [],
  });

  @override
  State<_CoachTopicChatSheet> createState() => _CoachTopicChatSheetState();
}

class _CoachTopicChatSheetState extends State<_CoachTopicChatSheet> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _isTyping = false;
  bool _showKeyPoints = false;
  late final List<Map<String, String>> _messages;

  @override
  void initState() {
    super.initState();
    _messages = [
      {
        'sender': 'coach',
        'text': widget.initialMessage,
      }
    ];
  }

  Future<void> _sendMessage(String query) async {
    if (query.trim().isEmpty || _isTyping) return;
    HapticFeedbackService.instance.lightImpact();

    setState(() {
      _messages.add({'sender': 'user', 'text': query.trim()});
      _textController.clear();
      _isTyping = true;
    });

    _scrollToBottom();

    try {
      final coachContext = await CoachContextBuilder.build();
      final answer = await LookMaxxingAIService.instance.consultCoach(
        query: '[Topic: ${widget.topicTag}] ${query.trim()}',
        context: coachContext,
      );
      if (!mounted) return;
      setState(() {
        _isTyping = false;
        _messages.add({'sender': 'coach', 'text': answer});
      });
      _scrollToBottom();
    } catch (e) {
      debugPrint('Coach consultation error: $e');
      if (!mounted) return;
      setState(() {
        _isTyping = false;
        _messages.add({
          'sender': 'coach',
          'text': 'Coach consultation encountered a temporary issue. Please ask again!',
        });
      });
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: Color(0xFF13151D),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        children: [
          // Drag handle
          Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 8),
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: const Color(0xFF1E222D),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.10),
                      width: 1,
                    ),
                  ),
                  child: Icon(
                    widget.icon,
                    color: const Color(0xFFE2E8F0),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        widget.subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF9EA3AE),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, color: Colors.white70),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(color: Color(0xFF22262E), height: 1),

          // Collapsible Core Protocol Reference & Action shortcuts
          if (widget.keyPoints.isNotEmpty || widget.actionLinks.isNotEmpty) ...[
            Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1D27),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.06),
                ),
              ),
              child: Column(
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => setState(() => _showKeyPoints = !_showKeyPoints),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          const Icon(LucideIcons.book_open, size: 16, color: Color(0xFF60A5FA)),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Core Protocol Summary & Tools',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFE2E8F0),
                              ),
                            ),
                          ),
                          Icon(
                            _showKeyPoints ? LucideIcons.chevron_up : LucideIcons.chevron_down,
                            size: 16,
                            color: const Color(0xFF9CA3AF),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_showKeyPoints) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final pt in widget.keyPoints)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    margin: const EdgeInsets.only(top: 5),
                                    width: 5,
                                    height: 5,
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(0xFF60A5FA),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      pt,
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: Color(0xFFD1D5DB),
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (widget.actionLinks.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final action in widget.actionLinks)
                                  InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: action.onTap,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(action.icon, size: 14, color: Colors.black),
                                          const SizedBox(width: 6),
                                          Text(
                                            action.label,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.black,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],

          // Chat message history
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              itemCount: _messages.length + (_isTyping ? 1 : 0),
              itemBuilder: (ctx, idx) {
                if (idx == _messages.length) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E222D),
                        borderRadius: BorderRadius.circular(18).copyWith(
                          bottomLeft: const Radius.circular(4),
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(Colors.white70),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            'Preparing your guidance...',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.white.withValues(alpha: 0.7),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final msg = _messages[idx];
                final isUser = msg['sender'] == 'user';
                return Align(
                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.78,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: isUser ? Colors.white : const Color(0xFF1E222D),
                      borderRadius: BorderRadius.circular(18).copyWith(
                        bottomRight: isUser ? const Radius.circular(4) : null,
                        bottomLeft: !isUser ? const Radius.circular(4) : null,
                      ),
                      border: isUser
                          ? null
                          : Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                    ),
                    child: Text(
                      msg['text']!,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.4,
                        color: isUser ? Colors.black : Colors.white,
                        fontWeight: isUser ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

          // Suggested Questions Chips
          SizedBox(
            height: 42,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: widget.suggestedQuestions.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (ctx, idx) {
                final q = widget.suggestedQuestions[idx];
                return ActionChip(
                  label: Text(
                    q,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFFD1D5DB),
                    ),
                  ),
                  backgroundColor: const Color(0xFF1E222D),
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  onPressed: () => _sendMessage(q),
                );
              },
            ),
          ),
          const SizedBox(height: 8),

          // Bottom input box
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      maxLength: 500,
                      buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Ask your ${widget.topicTag} Coach...',
                        hintStyle: const TextStyle(
                          color: Color(0xFF6B7280),
                          fontSize: 14,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF1E222D),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: _sendMessage,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                    ),
                    child: IconButton(
                      icon: const Icon(
                        LucideIcons.send,
                        color: Colors.black,
                        size: 18,
                      ),
                      onPressed: () => _sendMessage(_textController.text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
