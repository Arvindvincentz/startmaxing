import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

/// The photo of a meal — one image, a horizontal swipable gallery when a meal
/// has multiple photos, or a LiDAR depth map.
class MealPhotoWidget extends StatefulWidget {
  final File? photoFile;
  final List<File> photoFiles;
  final String? photoUrl;
  final ui.Image? depthImage;
  final Map<int, ui.Image>? depthImages;
  final Widget? overlayTrailing;
  final double height;

  /// Rounds the top corners. Defaults to false because the photo runs
  /// full-bleed under a transparent app bar.
  final bool roundedTop;

  /// Whether to smoothly fade out the bottom of the photo into transparency.
  final bool fadeBottom;

  /// Custom border radius applied to the gallery container.
  final BorderRadius? borderRadius;

  final ValueChanged<int>? onPageChanged;
  final VoidCallback? onTap;

  const MealPhotoWidget({
    super.key,
    this.photoFile,
    this.photoFiles = const [],
    this.photoUrl,
    this.depthImage,
    this.depthImages,
    this.overlayTrailing,
    this.onPageChanged,
    this.onTap,
    this.height = 280,
    this.roundedTop = false,
    this.fadeBottom = true,
    this.borderRadius,
  });

  @override
  State<MealPhotoWidget> createState() => _MealPhotoWidgetState();
}

class _MealPhotoWidgetState extends State<MealPhotoWidget> {
  late final PageController _pageController;
  int _activePage = 0;
  bool _isFitMode = true;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  List<File> get _allFiles {
    if (widget.photoFiles.isNotEmpty) return widget.photoFiles;
    if (widget.photoFile != null) return [widget.photoFile!];
    return const [];
  }

  void _goToPage(int page) {
    if (!_pageController.hasClients) return;
    final files = _allFiles;
    if (page < 0 || page >= files.length) return;
    _pageController.animateToPage(
      page,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _buildSlideContent(BuildContext context, int idx, List<File> files) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final depth = widget.depthImages?[idx] ??
        (idx == 0 ? widget.depthImage : null);

    Widget content;
    if (depth != null) {
      content = RawImage(
        image: depth,
        fit: _isFitMode ? BoxFit.contain : BoxFit.cover,
        alignment: Alignment.center,
        width: _isFitMode ? null : double.infinity,
        height: _isFitMode ? null : double.infinity,
      );
    } else if (idx < files.length) {
      final file = files[idx];
      content = Stack(
        fit: StackFit.expand,
        children: [
          // Ambient blurred backdrop: fills letterbox boundaries on unusual aspect ratios
          // so there is never awkward empty space, without any stretching.
          ClipRect(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
              child: Transform.scale(
                scale: 1.15,
                child: Image.file(
                  file,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
          // Subtle ambient contrast tint
          Container(
            color: isDark
                ? Colors.black.withValues(alpha: 0.40)
                : Colors.black.withValues(alpha: 0.20),
          ),
          // Primary meal photo:
          // In fit mode (default): BoxFit.contain guarantees full proportional scaling
          // without vertical stretching, while ambient blur fills letterbox areas without empty space.
          // In fill mode: BoxFit.cover fills container edge-to-edge.
          Center(
            child: Image.file(
              file,
              fit: _isFitMode ? BoxFit.contain : BoxFit.cover,
              alignment: Alignment.center,
              width: _isFitMode ? null : double.infinity,
              height: _isFitMode ? null : double.infinity,
              errorBuilder: (context, error, stackTrace) =>
                  _buildPlaceholderBackground(context),
            ),
          ),
        ],
      );
    } else if (widget.photoUrl != null && widget.photoUrl!.isNotEmpty) {
      content = Image.network(
        widget.photoUrl!,
        fit: _isFitMode ? BoxFit.contain : BoxFit.cover,
        alignment: Alignment.center,
        width: _isFitMode ? null : double.infinity,
        height: _isFitMode ? null : double.infinity,
        errorBuilder: (_, __, ___) => _buildPlaceholderBackground(context),
      );
    } else {
      content = _buildPlaceholderBackground(context);
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (widget.onTap != null) {
          widget.onTap!();
        } else if (files.isNotEmpty) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => _FullScreenMealPhotoViewer(
                files: files,
                initialIndex: idx,
              ),
            ),
          );
        }
      },
      child: content,
    );
  }

  @override
  Widget build(BuildContext context) {
    final files = _allFiles;
    final hasMultiple = files.length > 1;

    Widget imageLayer;
    if (hasMultiple) {
      imageLayer = PageView.builder(
        controller: _pageController,
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: files.length,
        onPageChanged: (idx) {
          setState(() => _activePage = idx);
          widget.onPageChanged?.call(idx);
        },
        itemBuilder: (context, idx) =>
            _buildSlideContent(context, idx, files),
      );
    } else if (widget.depthImage != null) {
      imageLayer = RawImage(
        image: widget.depthImage,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
      );
    } else if (files.isNotEmpty) {
      imageLayer = _buildSlideContent(context, 0, files);
    } else if (widget.photoUrl != null && widget.photoUrl!.isNotEmpty) {
      imageLayer = Image.network(
        widget.photoUrl!,
        fit: BoxFit.cover,
        alignment: Alignment.center,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => _buildPlaceholderBackground(context),
      );
    } else {
      imageLayer = _buildPlaceholderBackground(context);
    }

    if (widget.fadeBottom) {
      imageLayer = ShaderMask(
        shaderCallback: (rect) {
          return const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black,
              Colors.black,
              Colors.black87,
              Colors.transparent,
            ],
            stops: [0.0, 0.50, 0.78, 1.0],
          ).createShader(rect);
        },
        blendMode: BlendMode.dstIn,
        child: imageLayer,
      );
    }

    final resolvedBorderRadius = widget.borderRadius ??
        (widget.roundedTop
            ? const BorderRadius.only(
                topLeft: Radius.circular(19),
                topRight: Radius.circular(19),
              )
            : BorderRadius.zero);

    return ClipRRect(
      borderRadius: resolvedBorderRadius,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            imageLayer,

            if (widget.overlayTrailing != null)
              Positioned(
                top: 12,
                right: 16,
                child: widget.overlayTrailing!,
              ),

            // Fit / Fill Aspect Mode Toggle
            if (files.isNotEmpty)
              Positioned(
                top: 12,
                right: widget.overlayTrailing != null ? 60 : 14,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    setState(() {
                      _isFitMode = !_isFitMode;
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.18),
                      ),
                    ),
                    child: Icon(
                      _isFitMode
                          ? LucideIcons.maximize_2
                          : LucideIcons.minimize_2,
                      size: 13,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),

            // Gallery Counter Pill
            if (hasMultiple)
              Positioned(
                top: 12,
                left: 14,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.15),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        LucideIcons.image,
                        size: 12,
                        color: Color(0xFFC9EF00),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${_activePage + 1} / ${files.length}',
                        style: const TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Left chevron navigation button
            if (hasMultiple && _activePage > 0)
              Positioned(
                left: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _goToPage(_activePage - 1),
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.15),
                        ),
                      ),
                      child: const Icon(
                        LucideIcons.chevron_left,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  ),
                ),
              ),

            // Right chevron navigation button
            if (hasMultiple && _activePage < files.length - 1)
              Positioned(
                right: 8,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _goToPage(_activePage + 1),
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.15),
                        ),
                      ),
                      child: const Icon(
                        LucideIcons.chevron_right,
                        color: Colors.white,
                        size: 16,
                      ),
                    ),
                  ),
                ),
              ),

            // Interactive Indicator Dots
            if (hasMultiple)
              Positioned(
                bottom: widget.fadeBottom ? 42 : 12,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(files.length, (idx) {
                    final isActive = idx == _activePage;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _goToPage(idx),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        width: isActive ? 18 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: isActive
                              ? const Color(0xFFC9EF00)
                              : Colors.white.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    );
                  }),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholderBackground(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      color: isDark ? const Color(0xFF1A1A18) : const Color(0xFFE8E8E0),
      alignment: Alignment.center,
      child: Icon(
        Icons.restaurant,
        size: 42,
        color: isDark ? const Color(0xFF7E7E74) : const Color(0xFF9A9A90),
      ),
    );
  }
}

class _FullScreenMealPhotoViewer extends StatefulWidget {
  final List<File> files;
  final int initialIndex;

  const _FullScreenMealPhotoViewer({
    required this.files,
    required this.initialIndex,
  });

  @override
  State<_FullScreenMealPhotoViewer> createState() =>
      _FullScreenMealPhotoViewerState();
}

class _FullScreenMealPhotoViewerState extends State<_FullScreenMealPhotoViewer> {
  late final PageController _pageController;
  late int _currentIndex;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasMultiple = widget.files.length > 1;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            PageView.builder(
              controller: _pageController,
              itemCount: widget.files.length,
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              onPageChanged: (idx) => setState(() => _currentIndex = idx),
              itemBuilder: (context, idx) {
                return InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: Center(
                    child: Image.file(
                      widget.files[idx],
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Center(
                        child: Icon(
                          Icons.broken_image,
                          color: Colors.white54,
                          size: 48,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),

            // Top Bar
            Positioned(
              top: 16,
              left: 16,
              right: 16,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.15),
                        ),
                      ),
                      child: const Icon(
                        LucideIcons.x,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                  ),
                  if (hasMultiple)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.15),
                        ),
                      ),
                      child: Text(
                        '${_currentIndex + 1} / ${widget.files.length}',
                        style: const TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Left Chevron
            if (hasMultiple && _currentIndex > 0)
              Positioned(
                left: 16,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _pageController.previousPage(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.5),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        LucideIcons.chevron_left,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),

            // Right Chevron
            if (hasMultiple && _currentIndex < widget.files.length - 1)
              Positioned(
                right: 16,
                top: 0,
                bottom: 0,
                child: Center(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      _pageController.nextPage(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.5),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        LucideIcons.chevron_right,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
