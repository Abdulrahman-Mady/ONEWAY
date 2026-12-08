import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:timeago/timeago.dart' as timeago;
import 'package:url_launcher/url_launcher.dart';

import '/auth/firebase_auth/auth_util.dart';
import '/backend/schema/accessibility_reports_record.dart';
import '/core/analytics/analytics_service.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/backend/schema/favorites_record.dart';
import '/backend/schema/places_record.dart';
import '/backend/schema/reviews_record.dart';
import '/features/accessibility/accessibility_score.dart';
import '/features/discovery/place_share_service.dart';
import '/features/moderation/moderation_service.dart';
import '/features/moderation/report_content_sheet.dart';
import '/l10n/app_strings.dart';
import '/pages/authentication/authentication_widget.dart';
import '/pages/submit_accessibility_report/submit_accessibility_report_widget.dart';
import '/widgets/main_photo_picker_card.dart';

export 'place_categories.dart';
export 'place_explorer_page.dart';

class PlaceDetailPage extends StatefulWidget {
  const PlaceDetailPage({
    super.key,
    required this.place,
    this.openedFromDeepLink = false,
  });
  final PlacesRecord place;

  /// True when opened via a shared ONEWAY deep link (e.g. from WhatsApp).
  final bool openedFromDeepLink;

  @override
  State<PlaceDetailPage> createState() => _PlaceDetailPageState();
}

class _PlaceDetailPageState extends State<PlaceDetailPage> {
  bool _savingFavorite = false;
  bool _isFavorited = false;
  bool _isReadingAloud = false;
  final FlutterTts _tts = FlutterTts();

  // Reviews hidden for this user: blocked authors and reviews they reported.
  HiddenContent _hidden = HiddenContent.empty;
  bool _hiddenLoaded = false;
  StreamSubscription<HiddenContent>? _hiddenSub;
  Timer? _hiddenFallback;

  @override
  void initState() {
    super.initState();
    _checkFavorite();
    if (currentUserUid.isEmpty) {
      // Guest browse mode: no user-scoped block list to stream.
      _hiddenLoaded = true;
    } else {
      _hiddenSub = ModerationService.instance
          .hiddenContent(currentUserUid)
          .listen((hidden) {
        if (!mounted) return;
        setState(() {
          _hidden = hidden;
          _hiddenLoaded = true;
        });
      });
      // Never keep reviews behind a spinner if the lists are slow to arrive.
      _hiddenFallback = Timer(const Duration(seconds: 3), () {
        if (mounted && !_hiddenLoaded) setState(() => _hiddenLoaded = true);
      });
    }
    final compat = AccessibilityScorer.evaluatePlace(
      widget.place,
      mobilityType:
          currentUserDocument?.snapshotData['mobility_type'] as String?,
    );
    AnalyticsService.instance.logPlaceViewed(
      placeId: widget.place.reference.id,
      category: widget.place.category,
      scorePercent: compat.scorePercent,
      accessibilityLevel: compat.level.name,
      isPersonalized: compat.isPersonalized,
    );
  }

  /// Ensures a guest visitor is prompted cleanly to sign in before write actions.
  bool _ensureSignedInForAction(String actionLabelAr, String actionLabelEn) {
    if (currentUserUid.isNotEmpty && !currentUserIsAnonymous) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          S.t(
            context,
            'سجّل دخولك أولاً لـ$actionLabelAr.',
            'Sign in first to $actionLabelEn.',
          ),
        ),
        action: SnackBarAction(
          label: S.t(context, 'تسجيل الدخول', 'Sign In'),
          onPressed: () => context.pushNamed(AuthenticationWidget.routeName),
        ),
      ),
    );
    return false;
  }

  Future<void> _checkFavorite() async {
    final uid = currentUserUid;
    if (uid.isEmpty) return;
    try {
      final doc = await FavoritesRecord.collection
          .doc('${uid}_${widget.place.reference.id}')
          .get();
      if (mounted) {
        setState(() => _isFavorited = doc.exists);
      }
    } catch (_) {}
  }

  Future<void> _toggleFavorite() async {
    if (!_ensureSignedInForAction('حفظ المكان في المفضلة', 'save favorites')) {
      return;
    }
    final uid = currentUserUid;
    if (uid.isEmpty || _savingFavorite) return;
    setState(() => _savingFavorite = true);
    final id = '${uid}_${widget.place.reference.id}';
    final favorite = FavoritesRecord.collection.doc(id);
    try {
      if (_isFavorited) {
        await favorite.delete();
        if (mounted) {
          setState(() => _isFavorited = false);
          _showMessage(
              S.t(context, 'تمت الإزالة من المفضلة', 'Removed from favorites'));
        }
        AnalyticsService.instance.logFavoriteToggled(
          placeId: widget.place.reference.id,
          added: false,
        );
      } else {
        await favorite.set({
          'userId': uid,
          'placeId': widget.place.reference.id,
          'placeName': widget.place.name,
          'placePhoto': widget.place.photoUrl,
          'placeCategory': widget.place.category,
          'created_at': FieldValue.serverTimestamp(),
        });
        if (mounted) {
          setState(() => _isFavorited = true);
          _showMessage(
              S.t(context, 'تمت الإضافة إلى المفضلة', 'Added to favorites'));
        }
        AnalyticsService.instance.logFavoriteToggled(
          placeId: widget.place.reference.id,
          added: true,
        );
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        _showMessage(error.message ??
            S.t(context, 'تعذر تحديث المفضلة.', 'Could not update favorites.'));
      }
    } finally {
      if (mounted) setState(() => _savingFavorite = false);
    }
  }

  @override
  void dispose() {
    _hiddenSub?.cancel();
    _hiddenFallback?.cancel();
    try {
      _tts.stop();
    } catch (_) {}
    super.dispose();
  }

  Future<void> _toggleReadAloud() async {
    if (_isReadingAloud) {
      await _tts.stop();
      if (mounted) setState(() => _isReadingAloud = false);
      return;
    }

    final place = widget.place;
    final f = place.accessibilityFeatures;
    final isEn = S.isEn(context);
    final compat = AccessibilityScorer.evaluatePlace(
      place,
      mobilityType:
          currentUserDocument?.snapshotData['mobility_type'] as String?,
    );

    String statusSpoken(bool known, bool val, String arName) {
      if (!known) return '$arName لسه مش متحدد';
      return val ? '$arName متوفر' : '$arName مش متوفر';
    }

    final text = isEn
        ? '${place.name}, ${place.category} in ${place.city}. Accessibility score ${compat.scorePercent} percent. '
            '${place.isGenuinelyVerified ? "Field verified." : "Awaiting field audit."} '
            '${place.address.isNotEmpty ? "Address: ${place.address}." : ""}'
        : '${place.name}، تصنيفه ${place.category} في ${place.city}. '
            'نسبة ملاءمته ليك ${compat.scorePercent} في المية. '
            '${place.isGenuinelyVerified ? "المكان ده متراجع وموثق ميدانياً." : "المكان ده مضاف ولسه مستني فحص ميداني."} '
            '${statusSpoken(f.hasWheelchairEntrance(), f.wheelchairEntrance, "المدخل للكراسي")}، '
            'و${statusSpoken(f.hasRamp(), f.ramp, "الرامب")}، '
            'و${statusSpoken(f.hasSuitableElevator(), f.suitableElevator, "الأسانسير")}، '
            'و${statusSpoken(f.hasAccessibleRestroom(), f.accessibleRestroom, "الحمام المجهز")}. '
            '${place.openingHours.isNotEmpty ? "مواعيد العمل: ${place.openingHours}." : ""}';

    try {
      if (isEn) {
        await _tts.setLanguage('en-US');
      } else {
        final hasEg = await _tts.isLanguageAvailable('ar-EG');
        await _tts.setLanguage(hasEg == true ? 'ar-EG' : 'ar');
      }
      await _tts.setSpeechRate(0.48);
      _tts.setCompletionHandler(() {
        if (mounted) setState(() => _isReadingAloud = false);
      });
      if (mounted) setState(() => _isReadingAloud = true);
      await _tts.speak(text);
    } catch (_) {
      if (mounted) setState(() => _isReadingAloud = false);
    }
  }

  Future<void> _openNavigation() async {
    if (!widget.place.hasLocation()) {
      _showMessage('إحداثيات هذا المكان غير متوفرة بعد.');
      return;
    }
    final loc = widget.place.location!;
    final url =
        'https://www.google.com/maps/dir/?api=1&destination=${loc.latitude},${loc.longitude}&travelmode=walking';
    final uri = Uri.parse(url);
    try {
      if (await canLaunchUrl(uri)) {
        AnalyticsService.instance.logNavigationStarted(
          placeId: widget.place.reference.id,
          navigationMode: 'maps',
        );
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        _showMessage('تعذر فتح تطبيق الخرائط.');
      }
    } catch (e) {
      _showMessage('تعذر فتح الخرائط: $e');
    }
  }

  Future<void> _makeCall(String phone) async {
    final uri = Uri(scheme: 'tel', path: phone.replaceAll(' ', ''));
    try {
      if (await canLaunchUrl(uri)) await launchUrl(uri);
    } catch (_) {}
  }

  Future<void> _openWeb(String url) async {
    final target = url.startsWith('http') ? url : 'https://$url';
    final uri = Uri.parse(target);
    try {
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
  }

  Future<void> _openContributePhotoSheet({
    String initialSlot = 'entrance',
  }) async {
    if (!_ensureSignedInForAction(
      'مشاركة صورة للمدخل أو المنحدر',
      'contribute an accessibility photo',
    )) {
      return;
    }

    String selectedSlot = initialSlot;
    bool uploading = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (modalContext, setModalState) {
          final theme = FlutterFlowTheme.of(modalContext);

          Future<void> pickAndSubmit(ImageSource source) async {
            if (uploading) return;
            setModalState(() => uploading = true);
            try {
              final bytes =
                  await PlacePhotoUploadHelper.pickImageBytes(source: source);
              if (bytes == null) {
                if (modalContext.mounted) {
                  setModalState(() => uploading = false);
                }
                return;
              }
              final photoUrl = await PlacePhotoUploadHelper.uploadImageBytes(
                bytes: bytes,
                uid: currentUserUid,
                folder: 'places',
                prefix: 'community_${selectedSlot}_${widget.place.reference.id}',
              );
              await FirebaseFirestore.instance
                  .collection('placePhotoSuggestions')
                  .add({
                'place_id': widget.place.reference.id,
                'place_name': widget.place.name,
                'slot': selectedSlot,
                'photo_url': photoUrl,
                'submittedBy': currentUserUid,
                'submitter_name': currentUserDisplayName.isNotEmpty
                    ? currentUserDisplayName
                    : 'مستخدم ONEWAY',
                'status': 'pending',
                'created_at': FieldValue.serverTimestamp(),
              });
              if (ctx.mounted) Navigator.of(ctx).pop();
              if (mounted) {
                _showMessage(
                  S.t(
                    context,
                    'شكراً لمساهمتك! تم إرسال الصورة للمراجعة وستظهر فور اعتمادها ✓',
                    'Thank you! Your photo was submitted for review and will appear once approved.',
                  ),
                );
              }
            } catch (e) {
              if (modalContext.mounted) {
                setModalState(() => uploading = false);
              }
              if (mounted) {
                _showMessage(
                  S.t(
                    context,
                    'تعذر رفع الصورة الآن. تأكد من الاتصال وحاول مجدداً.',
                    'Could not upload photo right now. Check your connection and try again.',
                  ),
                );
              }
            }
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.add_a_photo_rounded, color: theme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          S.t(
                            modalContext,
                            'شارك بصورة وساعد غيرك',
                            'Share a Photo & Help Others',
                          ),
                          style: theme.titleMedium.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: S.t(modalContext, 'إغلاق', 'Close'),
                        onPressed:
                            uploading ? null : () => Navigator.of(ctx).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    S.t(
                      modalContext,
                      'صورة واضحة للمدخل أو المنحدر بتساعد مستخدمي الكراسي المتحركة يعرفوا المكان قبل ما يروحوا.',
                      'A clear entrance or ramp photo helps wheelchair users know what to expect before going.',
                    ),
                    style: theme.bodySmall.copyWith(
                      color: theme.secondaryText,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        selected: selectedSlot == 'entrance',
                        label: Text(S.t(
                            modalContext, 'المدخل / المنحدر', 'Entrance / Ramp')),
                        onSelected: uploading
                            ? null
                            : (_) =>
                                setModalState(() => selectedSlot = 'entrance'),
                      ),
                      ChoiceChip(
                        selected: selectedSlot == 'elevator',
                        label: Text(S.t(modalContext, 'المصعد', 'Elevator')),
                        onSelected: uploading
                            ? null
                            : (_) =>
                                setModalState(() => selectedSlot = 'elevator'),
                      ),
                      ChoiceChip(
                        selected: selectedSlot == 'restroom',
                        label: Text(S.t(modalContext, 'الحمام المجهز',
                            'Accessible Restroom')),
                        onSelected: uploading
                            ? null
                            : (_) =>
                                setModalState(() => selectedSlot = 'restroom'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (uploading)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                          const SizedBox(width: 12),
                          Text(S.t(modalContext, 'جارٍ ضغط ورفع الصورة...',
                              'Compressing and uploading photo...')),
                        ],
                      ),
                    )
                  else
                    Row(
                      children: [
                        if (!kIsWeb) ...[
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () =>
                                  pickAndSubmit(ImageSource.camera),
                              icon: const Icon(Icons.photo_camera_outlined),
                              label: Text(
                                  S.t(modalContext, 'التقط صورة', 'Camera')),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => pickAndSubmit(ImageSource.gallery),
                            icon: const Icon(Icons.photo_library_outlined),
                            label: Text(
                                S.t(modalContext, 'من المعرض', 'Gallery')),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showAddReviewDialog() {
    if (!_ensureSignedInForAction('إضافة تقييم', 'add a review')) {
      return;
    }
    double selectedRating = 5.0;
    final commentController = TextEditingController();
    bool submitting = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: EdgeInsets.only(
              left: 20,
              right: 20,
              top: 20,
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: Text(
                          'أضف تقييمك لمستوى الإتاحة',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        tooltip: 'إغلاق',
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: List.generate(5, (index) {
                        final starIndex = index + 1;
                        return IconButton(
                          tooltip: 'تقييم $starIndex من 5 نجوم',
                          icon: Icon(
                            starIndex <= selectedRating
                                ? Icons.star
                                : Icons.star_border,
                            color: const Color(0xFFD97706),
                            size: 36,
                          ),
                          onPressed: () => setModalState(
                              () => selectedRating = starIndex.toDouble()),
                        );
                      }),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: commentController,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'ملاحظاتك عن تجربة المكان',
                      hintText:
                          'مثال: المنحدر ممتاز ومناسب للكراسي، لكن الباب يحتاج مساعدة للفتح.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: submitting
                        ? null
                        : () async {
                            if (currentUserUid.isEmpty ||
                                currentUserIsAnonymous) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text(
                                        'يرجى تسجيل الدخول بحساب لإضافة تقييم.')),
                              );
                              return;
                            }
                            if (commentController.text.trim().isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text('يرجى كتابة تعليق توضيحي.')),
                              );
                              return;
                            }
                            setModalState(() => submitting = true);
                            try {
                              await ReviewsRecord.collection.add({
                                'place_id': widget.place.reference.id,
                                'createdBy': currentUserUid,
                                'user_name': currentUserDisplayName.isNotEmpty
                                    ? currentUserDisplayName
                                    : 'مستخدم ONEWAY',
                                'rating': selectedRating,
                                'comment': commentController.text.trim(),
                                'status': 'published',
                                'created_at': FieldValue.serverTimestamp(),
                              });
                              AnalyticsService.instance.logReviewSubmitted(
                                placeId: widget.place.reference.id,
                                rating: selectedRating,
                              );
                              if (ctx.mounted) Navigator.pop(ctx);
                              _showMessage(
                                  'تم إضافة تقييمك بنجاح. شكراً لمساهمتك!');
                            } catch (e) {
                              setModalState(() => submitting = false);
                              final denied = e is FirebaseException &&
                                  e.code == 'permission-denied';
                              _showMessage(denied
                                  ? 'تعذر نشر التقييم. إذا كان حسابك موقوفاً عن النشر فتواصل مع الدعم.'
                                  : 'تعذر إضافة التقييم. تحقق من الاتصال وحاول مرة أخرى.');
                            }
                          },
                    child: Text(submitting ? 'جارٍ الحفظ...' : 'نشر التقييم'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showMessage(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _sharePlace({String source = 'place_details'}) async {
    await PlaceShareService.shareFromContext(
      context,
      widget.place,
      source: source,
    );
  }

  Future<void> _copyPlaceLink() async {
    await PlaceShareService.copyDeepLinkFromContext(
      context,
      widget.place,
      source: 'place_details',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final place = widget.place;
    final features = place.accessibilityFeatures;
    return Scaffold(
      appBar: AppBar(
        title: Text(place.name),
        actions: [
          IconButton(
            tooltip: _isReadingAloud
                ? S.t(context, 'إيقاف القراءة الصوتية', 'Stop reading aloud')
                : S.t(context, 'استمع لتفاصيل المكان باللهجة المصرية',
                    'Listen to place details'),
            onPressed: _toggleReadAloud,
            icon: Icon(
              _isReadingAloud
                  ? Icons.stop_circle_outlined
                  : Icons.volume_up_rounded,
              color: _isReadingAloud ? theme.error : theme.primary,
            ),
          ),
          IconButton(
            tooltip: S.t(context, 'ابعت تفاصيل الإتاحة لصاحبك/مرافقك',
                'Send accessibility details to a friend/companion'),
            onPressed: () => _sharePlace(source: 'appbar'),
            icon: const Icon(Icons.share_outlined),
          ),
          IconButton(
            tooltip: _isFavorited
                ? S.t(context, 'إزالة من المفضلة', 'Remove from Favorites')
                : S.t(context, 'إضافة إلى المفضلة', 'Add to Favorites'),
            onPressed: _savingFavorite ? null : _toggleFavorite,
            icon: _savingFavorite
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(
                    _isFavorited ? Icons.favorite : Icons.favorite_border,
                    color: _isFavorited ? theme.error : null,
                  ),
          ),
        ],
      ),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (widget.openedFromDeepLink) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: theme.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.verified_user_outlined,
                        color: theme.primary, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        S.t(
                          context,
                          'تفاصيل الإتاحة وصور المدخل والمنحدر عبر رابط ONEWAY المباشر',
                          'Accessibility details and entrance/ramp photos via ONEWAY direct link',
                        ),
                        style: theme.bodySmall.copyWith(
                          color: theme.primaryText,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: place.photoUrl.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: place.photoUrl,
                      height: 200,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      placeholder: (_, _) => Container(
                        height: 200,
                        color: theme.surfaceVariant,
                        alignment: Alignment.center,
                        child: const CircularProgressIndicator(strokeWidth: 2),
                      ),
                      errorWidget: (_, _, _) => Image.asset(
                        'assets/images/hero_pyramids.jpg',
                        height: 200,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    )
                  : Image.asset(
                      'assets/images/hero_pyramids.jpg',
                      height: 200,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _StatusChip(status: place.effectiveVerificationStatus),
                CompatibilityBadge(
                  result: AccessibilityScorer.evaluatePlace(
                    place,
                    mobilityType: currentUserDocument
                        ?.snapshotData['mobility_type'] as String?,
                  ),
                ),
                if (place.category.isNotEmpty)
                  Chip(
                    backgroundColor: theme.primary.withValues(alpha: 0.12),
                    side: BorderSide(
                      color: theme.primary.withValues(alpha: 0.28),
                    ),
                    label: Text(
                      place.category,
                      style: TextStyle(
                        color: theme.primaryDark,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              place.description.isEmpty
                  ? 'لا يوجد وصف متاح بعد.'
                  : place.description,
              style: const TextStyle(fontSize: 15, height: 1.5),
            ),
            const SizedBox(height: 20),

            // Navigation & Contact Actions
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: theme.info,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: _openNavigation,
                    icon: const Icon(Icons.directions),
                    label: Text(S.t(context, 'الاتجاهات على الخريطة',
                        'Directions')),
                  ),
                ),
                if (place.phoneNumber.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: S.t(context, 'اتصال هاتفياً', 'Call'),
                    onPressed: () => _makeCall(place.phoneNumber),
                    icon: const Icon(Icons.phone),
                  ),
                ],
                if (place.website.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: S.t(context, 'زيارة الموقع', 'Website'),
                    onPressed: () => _openWeb(place.website),
                    icon: const Icon(Icons.language),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),

            // Companion WhatsApp Deep-Link CTA
            _CompanionWhatsAppShareCard(
              onShareWhatsApp: () => _sharePlace(source: 'companion_cta'),
              onCopyLink: _copyPlaceLink,
              hasEntrancePhoto: place.hasEntrancePhotoUrl(),
            ),
            const SizedBox(height: 22),

            // Detailed Accessibility Photos: Entrance/Ramp, Elevator, Restroom
            // Placed right under the primary CTAs so companions opening the
            // deep link see the entrance & ramp photos immediately.
            Row(
              children: [
                Icon(Icons.photo_camera_outlined,
                    size: 20, color: theme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    S.t(context, 'صور المدخل والمنحدر والإتاحة',
                        'Entrance, Ramp & Accessibility Photos'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _openContributePhotoSheet(),
                  icon: const Icon(Icons.add_a_photo_outlined, size: 17),
                  label: Text(S.t(context, 'شارك بصورة', 'Add photo')),
                ),
              ],
            ),
            const SizedBox(height: 10),
            _DetailedAccessibilityPhotos(
              entranceUrl: place.entrancePhotoUrl,
              elevatorUrl: place.elevatorPhotoUrl,
              restroomUrl: place.restroomPhotoUrl,
              onContributePhoto: (slotKey) =>
                  _openContributePhotoSheet(initialSlot: slotKey),
            ),
            const SizedBox(height: 18),

            // Active Moderator-Confirmed Barrier Alerts for this place
            _ActiveBarrierAlertsSection(placeId: place.reference.id),

            // Accessibility Features
            Text(
              S.t(context, 'معلومات الإتاحة الموثقة', 'Accessibility Features'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            _FeatureRow(
                label: S.t(context, 'مدخل مناسب للكرسي المتحرك',
                    'Wheelchair-accessible entrance'),
                known: features.hasWheelchairEntrance(),
                value: features.wheelchairEntrance),
            _FeatureRow(
                label: S.t(context, 'منحدر (Ramp)', 'Ramp available'),
                known: features.hasRamp(),
                value: features.ramp),
            _FeatureRow(
                label: S.t(context, 'مصعد مجهز ومناسب', 'Suitable elevator'),
                known: features.hasSuitableElevator(),
                value: features.suitableElevator),
            _FeatureRow(
                label: S.t(context, 'حمام مخصص لذوي الإعاقة',
                    'Accessible restroom'),
                known: features.hasAccessibleRestroom(),
                value: features.accessibleRestroom),
            _FeatureRow(
                label: S.t(context, 'موقف سيارات مخصص ومجهز',
                    'Accessible parking'),
                known: features.hasAccessibleParking(),
                value: features.accessibleParking),
            if (features.corridorWidth.isNotEmpty)
              _InfoRow(
                  label: S.t(context, 'عرض الممرات', 'Corridor width'),
                  value: features.corridorWidth),
            if (features.entranceObstacles.isNotEmpty)
              _InfoRow(
                  label: S.t(context, 'عوائق المدخل إن وجدت',
                      'Entrance obstacles'),
                  value: features.entranceObstacles),
            if (place.amenities.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                S.t(context, 'التجهيزات والخدمات المتوفرة', 'Available Amenities'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: place.amenities
                    .map(
                      (a) => Chip(
                        avatar: Icon(Icons.check_circle_outline_rounded,
                            size: 16, color: theme.primary),
                        label: Text(a),
                        backgroundColor: theme.primary.withValues(alpha: 0.08),
                        side: BorderSide(
                          color: theme.primary.withValues(alpha: 0.25),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
            const SizedBox(height: 20),

            // Place Address & Verification Info
            Text(
                S.t(context, 'تفاصيل العنوان والتحقق',
                    'Address & Verification'),
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            if (place.address.isNotEmpty)
              _InfoRow(
                  label: S.t(context, 'العنوان', 'Address'),
                  value: place.address),
            if (place.city.isNotEmpty)
              _InfoRow(
                  label: S.t(context, 'المدينة / المحافظة', 'City / Governorate'),
                  value: '${place.city} - ${place.governorate}'),
            if (place.openingHours.isNotEmpty)
              _InfoRow(
                  label: S.t(context, 'مواعيد العمل', 'Opening hours'),
                  value: place.openingHours),
            _InfoRow(
                label: S.t(context, 'حالة التحقق', 'Verification status'),
                value: _statusLabel(context, place.effectiveVerificationStatus)),
            // Only a real ONEWAY field visit has a date here; publishing a
            // place also sets last_verified_at, which is not a visit.
            _InfoRow(
                label: S.t(context, 'آخر زيارة ميدانية من ONEWAY',
                    'Last ONEWAY field visit'),
                value: !place.isGenuinelyVerified || place.fieldCheckedAt == null
                    ? S.t(context, 'لم تتم زيارة ميدانية بعد',
                        'Not visited yet')
                    : '${place.fieldCheckedAt!.day}/${place.fieldCheckedAt!.month}/${place.fieldCheckedAt!.year}'),
            const SizedBox(height: 24),

            // Community Reviews Section
            Row(
              children: [
                Expanded(
                  child: Text(
                    S.t(context, 'تقييمات وتجارب المجتمع',
                        'Community Reviews'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _showAddReviewDialog,
                  icon: const Icon(Icons.rate_review_outlined, size: 18),
                  label: Text(S.t(context, 'أضف تقييمك', 'Add review')),
                ),
              ],
            ),
            const SizedBox(height: 8),
            StreamBuilder<QuerySnapshot>(
              stream: ReviewsRecord.collection
                  .where('place_id', isEqualTo: place.reference.id)
                  .where('status', isEqualTo: 'published')
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      S.t(context, 'تعذر تحميل التقييمات حالياً.',
                          'Could not load reviews right now.'),
                      textAlign: TextAlign.center,
                      style: FlutterFlowTheme.of(context).bodySmall,
                    ),
                  );
                }
                if (!snapshot.hasData || !_hiddenLoaded) {
                  return const Center(child: CircularProgressIndicator());
                }
                final allReviews = snapshot.data!.docs
                    .map(ReviewsRecord.fromSnapshot)
                    .toList();
                final reviews = allReviews
                    .where((r) => !_hidden.hidesReview(
                          reviewId: r.reference.id,
                          authorId: r.createdBy,
                        ))
                    .toList();
                final hiddenCount = allReviews.length - reviews.length;

                if (reviews.isEmpty && hiddenCount > 0) {
                  return Card(
                    color: theme.surfaceVariant,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        S.t(
                          context,
                          'التقييمات هنا مخفية لأنك حظرت كاتبيها أو أبلغت عنها.',
                          'Reviews here are hidden because you blocked their authors or reported them.',
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }

                if (reviews.isEmpty) {
                  return Card(
                    color: theme.surfaceVariant,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          Icon(Icons.star_outline,
                              size: 36, color: theme.tertiary),
                          const SizedBox(height: 8),
                          Text(
                            S.t(
                              context,
                              'كن أول من يقيّم مستوى الإتاحة في هذا المكان!',
                              'Be the first to review accessibility at this place!',
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: _showAddReviewDialog,
                            child: Text(S.t(context, 'كتابة أول تقييم',
                                'Write first review')),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final avgRating =
                    reviews.map((r) => r.rating).reduce((a, b) => a + b) /
                        reviews.length;

                return Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.tertiaryLight,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.star,
                              color: Color(0xFFB45309), size: 28),
                          const SizedBox(width: 8),
                          Text(
                            avgRating.toStringAsFixed(1),
                            style: const TextStyle(
                                fontSize: 20, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'من 5 (${reviews.length} تقييم)',
                            style: TextStyle(color: theme.secondaryText),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    ...reviews.map((r) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        r.userName.isEmpty
                                            ? 'مستخدم ONEWAY'
                                            : r.userName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: List.generate(
                                        5,
                                        (i) => Icon(
                                          i < r.rating.round()
                                              ? Icons.star
                                              : Icons.star_border,
                                          color: theme.tertiary,
                                          size: 16,
                                        ),
                                      ),
                                    ),
                                    if (r.createdBy.isNotEmpty &&
                                        r.createdBy != currentUserUid)
                                      ReviewModerationMenu(
                                        reviewId: r.reference.id,
                                        authorId: r.createdBy,
                                        authorName: r.userName,
                                        placeId: place.reference.id,
                                        comment: r.comment,
                                      ),
                                  ],
                                ),
                                if (r.comment.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(r.comment),
                                ],
                              ],
                            ),
                          ),
                        )),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),

            // Report problem button (strictly linked to this registered place)
            OutlinedButton.icon(
              onPressed: () {
                if (!_ensureSignedInForAction(
                    'إرسال بلاغ عن عائق', 'report a barrier')) {
                  return;
                }
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => SubmitAccessibilityReportWidget(place: place),
                ));
              },
              icon: Icon(Icons.report_problem_outlined,
                  color: theme.error),
              label: Text(
                  S.t(context, 'الإبلاغ عن معلومة غير دقيقة أو عائق بهذا المكان',
                      'Report an inaccuracy or barrier at this place'),
                  style: TextStyle(color: theme.error)),
            ),
            TextButton.icon(
              onPressed: () {
                if (!_ensureSignedInForAction(
                    'الإبلاغ عن محتوى غير لائق', 'report content')) {
                  return;
                }
                showReportContentSheet(
                  context,
                  ReportTarget.place(
                    placeId: place.reference.id,
                    name: place.name,
                  ),
                );
              },
              icon: Icon(Icons.flag_outlined,
                  size: 18, color: theme.secondaryText),
              label: Text(
                S.t(context, 'الإبلاغ عن صور أو محتوى غير لائق في هذا المكان',
                    'Report inappropriate photos or content for this place'),
                style: TextStyle(color: theme.secondaryText),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              S.t(
                context,
                'تُفتح الاتجاهات بوضع المشي (Walking) كإرشاد تقريبي ولا تمثل مساراً معتمداً 100% للكرسي المتحرك.',
                'Directions open in pedestrian walking mode and are not guaranteed wheelchair-accessible paths.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: theme.secondaryText),
            ),
          ],
        ),
      );
  }
}

/// Delegates directly to [SubmitAccessibilityReportWidget] so all barrier
/// reports follow the single registered-places-only workflow.
class SubmitReportPage extends StatelessWidget {
  const SubmitReportPage({super.key, required this.place});
  final PlacesRecord place;

  @override
  Widget build(BuildContext context) =>
      SubmitAccessibilityReportWidget(place: place);
}

class FavoritePlacesPage extends StatelessWidget {
  const FavoritePlacesPage({super.key});

  Future<void> _openFavoritePlace(
    BuildContext context,
    FavoritesRecord favorite,
  ) async {
    if (favorite.placeId.trim().isEmpty) return;
    try {
      final place = await PlacesRecord.getDocumentOnce(
        PlacesRecord.collection.doc(favorite.placeId),
      );
      if (!context.mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => PlaceDetailPage(place: place)),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تعذر فتح تفاصيل هذا المكان حالياً.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          appBar: AppBar(title: const Text('المفضلة')),
          body: StreamBuilder<QuerySnapshot>(
            stream: FavoritesRecord.collection
                .where('userId', isEqualTo: currentUserUid)
                .limit(100)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.hasError) return _ErrorState(error: snapshot.error);
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final favorites = snapshot.data!.docs
                  .map(FavoritesRecord.fromSnapshot)
                  .toList();
              if (favorites.isEmpty) {
                return const _EmptyState(
                    message: 'لم تضف أي أماكن إلى المفضلة بعد.');
              }
              return ListView.builder(
                itemCount: favorites.length,
                itemBuilder: (ctx, index) {
                  final favorite = favorites[index];
                  return ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: Text(favorite.placeName),
                    subtitle: Text(favorite.placeCategory),
                    onTap: () => _openFavoritePlace(ctx, favorite),
                    trailing: IconButton(
                      tooltip: 'إزالة من المفضلة',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => favorite.reference.delete(),
                    ),
                  );
                },
              );
            },
          ),
        ),
      );
}

class _FeatureRow extends StatelessWidget {
  const _FeatureRow(
      {required this.label, required this.known, required this.value});
  final String label;
  final bool known;
  final bool value;
  @override
  Widget build(BuildContext context) => ListTile(
        leading: Icon(
            known
                ? (value ? Icons.check_circle : Icons.cancel)
                : Icons.help_outline,
            color: known ? (value ? Colors.teal : Colors.red) : Colors.orange),
        title: Text(label),
        trailing: Text(
          known
              ? (value
                  ? S.t(context, 'متاح', 'Available')
                  : S.t(context, 'غير متاح', 'Unavailable'))
              : S.t(context, 'غير معروف', 'Unknown'),
        ),
      );
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) =>
      ListTile(title: Text(label), trailing: Text(value));
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});
  final String status;
  @override
  Widget build(BuildContext context) =>
      Chip(label: Text(_statusLabel(context, status)));
}

String _statusLabel(BuildContext context, String status) => switch (status) {
      'verified' =>
        S.t(context, 'تم التحقق ميدانياً ✓', 'Field-verified ✓'),
      'pendingFieldAudit' =>
        S.t(context, 'مضاف - بانتظار فحص ميداني', 'Listed — awaiting field audit'),
      'needsUpdate' => S.t(context, 'يحتاج إلى تحديث', 'Needs update'),
      'incomplete' => S.t(context, 'معلومات غير مكتملة', 'Incomplete details'),
      'reportUnderReview' =>
        S.t(context, 'بلاغ قيد المراجعة', 'Report under review'),
      _ => S.t(context, 'معلومات غير مكتملة', 'Incomplete details'),
    };

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    this.message =
        'لا توجد أماكن مطابقة. أزل بعض الفلاتر أو أضف مكاناً للمراجعة.',
  });

  final String message;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Center(
          child: Text(
            message,
            textAlign: TextAlign.center,
          ),
        ),
      );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error});
  final Object? error;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
            child: Text(
                'تعذر تحميل البيانات. تحقق من الاتصال والصلاحيات ثم أعد المحاولة.\n$error',
                textAlign: TextAlign.center)),
      );
}

/// Detailed accessibility photo cards for Entrance/Ramp, Elevator, and Restroom
/// with a full-screen zoomable lightbox viewer.
class _CompanionWhatsAppShareCard extends StatelessWidget {
  const _CompanionWhatsAppShareCard({
    required this.onShareWhatsApp,
    required this.onCopyLink,
    required this.hasEntrancePhoto,
  });

  final VoidCallback onShareWhatsApp;
  final VoidCallback onCopyLink;
  final bool hasEntrancePhoto;

  // High-contrast WhatsApp green (#0E7A46 on white has > 5.3:1 contrast ratio,
  // satisfying WCAG 2.2 AA).
  static const Color _whatsAppGreen = Color(0xFF0E7A46);

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _whatsAppGreen.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: _whatsAppGreen.withValues(alpha: 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: _whatsAppGreen,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: onShareWhatsApp,
                  icon: const FaIcon(FontAwesomeIcons.whatsapp, size: 20),
                  label: Text(
                    S.t(
                      context,
                      'ابعت تفاصيل الإتاحة لصاحبك/مرافقك',
                      'Send accessibility details to a friend/companion',
                    ),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: S.t(context, 'نسخ رابط المكان المباشر',
                    'Copy direct place link'),
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: onCopyLink,
                icon: const Icon(Icons.link_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            hasEntrancePhoto
                ? S.t(
                    context,
                    'يبعت رابط مباشر على واتساب يفتح صفحة المكان بصور المدخل والمنحدر وتفاصيل الإتاحة.',
                    'Sends a direct WhatsApp link opening this place with entrance & ramp photos.',
                  )
                : S.t(
                    context,
                    'يبعت رابط مباشر على واتساب يفتح بطاقة المكان وتفاصيل الإتاحة الكاملة.',
                    'Sends a direct WhatsApp link opening this place card and full accessibility details.',
                  ),
            style: theme.bodySmall.copyWith(
              color: theme.secondaryText,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shows moderator-verified active barrier reports for this place directly
/// above the accessibility checklist so visitors know about broken elevators
/// or blocked ramps before heading out.
class _ActiveBarrierAlertsSection extends StatelessWidget {
  const _ActiveBarrierAlertsSection({required this.placeId});

  final String placeId;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return StreamBuilder<QuerySnapshot>(
      stream: AccessibilityReportsRecord.collection
          .where('place_id', isEqualTo: placeId)
          .where('status', isEqualTo: 'verified')
          .limit(5)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return const SizedBox.shrink();
        }
        final reports = snapshot.data!.docs
            .map(AccessibilityReportsRecord.fromSnapshot)
            .toList()
          ..sort((a, b) {
            final ta = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
            final tb = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
            return tb.compareTo(ta);
          });

        return Container(
          margin: const EdgeInsets.only(bottom: 20),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.warning.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: theme.warning.withValues(alpha: 0.5),
              width: 1.4,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: theme.warning, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      S.t(
                        context,
                        'تنبيه عوائق نشطة في هذا المكان (${reports.length})',
                        'Active barrier alerts at this place (${reports.length})',
                      ),
                      style: theme.titleSmall.copyWith(
                        fontWeight: FontWeight.w800,
                        color: theme.primaryText,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              for (final r in reports) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (r.problemCategory.isNotEmpty)
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: theme.error.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  r.problemCategory,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.bodySmall.copyWith(
                                    color: theme.error,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ),
                            ),
                          const Spacer(),
                          if (r.createdAt != null)
                            Text(
                              timeago.format(
                                r.createdAt!,
                                locale: S.isEn(context) ? 'en' : 'ar',
                              ),
                              style: theme.bodySmall.copyWith(
                                color: theme.secondaryText,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                      if (r.description.trim().isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          r.description.trim(),
                          style: theme.bodySmall.copyWith(
                            color: theme.primaryText,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _DetailedAccessibilityPhotos extends StatelessWidget {
  const _DetailedAccessibilityPhotos({
    required this.entranceUrl,
    required this.elevatorUrl,
    required this.restroomUrl,
    this.onContributePhoto,
  });

  final String entranceUrl;
  final String elevatorUrl;
  final String restroomUrl;
  final void Function(String slotKey)? onContributePhoto;

  void _openPhotoViewer(BuildContext context, String title, String url) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 4.0,
                child: CachedNetworkImage(
                  imageUrl: url,
                  fit: BoxFit.contain,
                  placeholder: (_, _) => const Center(
                    child: CircularProgressIndicator(color: Colors.white70),
                  ),
                  errorWidget: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white54,
                    size: 64,
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final slots = <({
      String key,
      String title,
      IconData icon,
      String url,
    })>[
      (
        key: 'entrance',
        title: S.t(context, 'المدخل / المنحدر', 'Entrance / Ramp'),
        icon: Icons.accessible_rounded,
        url: entranceUrl.trim(),
      ),
      (
        key: 'elevator',
        title: S.t(context, 'المصعد', 'Elevator'),
        icon: Icons.elevator_rounded,
        url: elevatorUrl.trim(),
      ),
      (
        key: 'restroom',
        title: S.t(context, 'دورة المياه المهيأة', 'Accessible Restroom'),
        icon: Icons.wc_rounded,
        url: restroomUrl.trim(),
      ),
    ];

    return SizedBox(
      height: 162,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: slots.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final slot = slots[index];
          final hasPhoto = slot.url.isNotEmpty;
          return InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: hasPhoto
                ? () => _openPhotoViewer(context, slot.title, slot.url)
                : (onContributePhoto != null
                    ? () => onContributePhoto!(slot.key)
                    : null),
            child: Container(
              width: 158,
              decoration: BoxDecoration(
                color: theme.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: hasPhoto
                      ? theme.primary
                      : theme.primary.withValues(alpha: 0.35),
                  width: hasPhoto ? 1.5 : 1,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: hasPhoto
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              CachedNetworkImage(
                                imageUrl: slot.url,
                                fit: BoxFit.cover,
                                placeholder: (_, _) => Container(
                                  color: theme.surfaceVariant,
                                  alignment: Alignment.center,
                                  child: const SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                ),
                                errorWidget: (_, _, _) => Container(
                                  color: theme.surfaceVariant,
                                  child: Icon(
                                    Icons.broken_image_outlined,
                                    color: theme.secondaryText,
                                    size: 32,
                                  ),
                                ),
                              ),
                              Positioned(
                                top: 6,
                                left: 6,
                                child: Container(
                                  padding: const EdgeInsets.all(4),
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Icon(
                                    Icons.zoom_in_rounded,
                                    color: Colors.white,
                                    size: 16,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Container(
                            color: theme.primary.withValues(alpha: 0.05),
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.add_a_photo_outlined,
                                    color: theme.primary, size: 28),
                                const SizedBox(height: 6),
                                Text(
                                  S.t(context, 'صوّر وساعد غيرك',
                                      'Tap to add photo'),
                                  textAlign: TextAlign.center,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.bodySmall.copyWith(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: theme.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                    color: theme.surface,
                    child: Row(
                      children: [
                        Icon(slot.icon, size: 15, color: theme.primary),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            slot.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.bodySmall.copyWith(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: theme.primaryText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
