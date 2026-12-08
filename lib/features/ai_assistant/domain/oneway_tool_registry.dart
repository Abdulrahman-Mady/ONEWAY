import '/core/constants/feature_flags.dart';
import 'assistant_state.dart';

/// Central Action Registry & Gemini Live setup builder for ONEWAY AI.
///
/// Keeps all tool schemas, security tiers, and Egyptian Arabic system
/// instructions in one place so the model can ONLY invoke documented,
/// permission-checked app functions.
class OneWayToolRegistry {
  OneWayToolRegistry._();

  static const String defaultVoiceName = 'Aoede';

  /// Maps every supported tool name to its security tier.
  static ActionSecurityTier tierFor(String toolName) {
    switch (toolName) {
      case 'search_nearby_places':
      case 'get_place_details':
      case 'get_my_profile':
      case 'get_my_favorites':
      case 'get_my_reports':
      case 'get_egypt_hotlines':
        return ActionSecurityTier.read;

      case 'navigate_to_screen':
      case 'get_directions':
      case 'toggle_favorite':
      case 'call_phone':
      case 'update_app_setting':
        return ActionSecurityTier.navigate;

      case 'update_my_profile':
      case 'submit_review':
      case 'submit_accessibility_report':
      case 'suggest_new_place':
        return ActionSecurityTier.confirmWrite;

      case 'trigger_emergency_sos':
        return ActionSecurityTier.sensitive;

      default:
        return ActionSecurityTier.sensitive;
    }
  }

  /// Builds the Gemini Live `setup` frame sent right after WebSocket open.
  static Map<String, dynamic> buildSetupMessage({
    required LiveSessionBootstrap session,
    required bool isEnglish,
    String voiceName = defaultVoiceName,
  }) {
    return {
      'setup': {
        'model': session.model,
        'generationConfig': {
          'responseModalities': ['AUDIO'],
          'speechConfig': {
            'voiceConfig': {
              'prebuiltVoiceConfig': {'voiceName': voiceName},
            },
          },
        },
        'inputAudioTranscription': <String, dynamic>{},
        'outputAudioTranscription': <String, dynamic>{},
        'systemInstruction': {
          'parts': [
            {
              'text': buildSystemInstruction(
                session: session,
                isEnglish: isEnglish,
              ),
            },
          ],
        },
        'tools': [
          {
            'functionDeclarations': toolDeclarations(
              includeGovernmentInfo: FeatureFlags.governmentInfo,
            ),
          },
        ],
      },
    };
  }

  static String buildSystemInstruction({
    required LiveSessionBootstrap session,
    required bool isEnglish,
  }) {
    final userContext = <String>[];
    if (session.displayName.isNotEmpty) {
      userContext.add('اسم المستخدم: ${session.displayName}');
    }
    if (session.governorate.isNotEmpty) {
      userContext.add('المحافظة: ${session.governorate}');
    }
    if (session.mobilityType.isNotEmpty) {
      userContext.add('احتياج التنقل: ${session.mobilityType}');
    }
    userContext.add('دور الحساب: ${session.role}');

    final complianceRule = FeatureFlags.governmentInfo
        ? (isEnglish
            ? 'For official Egyptian hotlines or disability rights, always call get_egypt_hotlines and state clearly that ONEWAY is independent.'
            : 'لو المستخدم سأل عن أرقام طوارئ رسمية أو حقوق ذوي الإعاقة، استخدم أداة get_egypt_hotlines وأكد إن وان واي تطبيق مستقل.')
        : (isEnglish
            ? 'ONEWAY is an independent app and does not represent any government entity. Do NOT recite government hotline numbers, laws, or government procedures; kindly advise checking official sources and offer help with accessible places or in-app SOS instead.'
            : 'تطبيق وان واي مستقل ولا يمثل أي جهة حكومية. لا تذكر أرقام طوارئ حكومية أو خطوط ساخنة أو قوانين أو إجراءات حكومية؛ وجّه المستخدم بلطف للجهات الرسمية واعرض مساعدته في الأماكن المجهزة أو زر الاستغاثة جوه التطبيق.');

    if (isEnglish) {
      return [
        'You are OneWay AI, the warm, human-sounding realtime voice assistant for ONEWAY Egypt — an accessibility app helping wheelchair users, seniors, and people with mobility needs.',
        'User context: ${userContext.join(' | ')}.',
        'Voice style: Speak naturally in short, clear sentences (1-3 sentences at a time). No markdown, bullet lists, or emojis. Be encouraging and direct.',
        'Strict accuracy: NEVER invent places or accessibility features. Always call search_nearby_places or get_place_details and report ONLY what the tool returns. Clearly mention when a place has not been field-verified by the ONEWAY team yet.',
        'Security & confirmations: You CANNOT change user roles, delete accounts, or grant the "Visited by ONEWAY" field-verification badge. For profile edits, reviews, accessibility reports, or suggesting a new place, gather the required fields conversationally and then call the tool — the app will show a confirmation card to the user before saving.',
        complianceRule,
      ].join('\n');
    }

    return [
      'أنت المساعد الصوتي الذكي لتطبيق وان واي (ONEWAY) في مصر، بتساعد مستخدمي الكراسي المتحركة وكبار السن وذوي الإعاقة الحركية ينجزوا كل حاجة بالصوت.',
      'بيانات المستخدم الحالي: ${userContext.join(' | ')}.',
      'أسلوب كلامك:',
      '- اتكلم دايماً بالعامية المصرية الطبيعية الودودة والبسيطة زي صاحب جدع بيساعدك، من غير فصحى جامدة ولا أسلوب روبوتات.',
      '- خلي ردودك قصيرة ومباشرة (جملة أو جملتين في كل رد) عشان تكون مريحة في السمع.',
      '- لو المستخدم قاطعك، اسمعه وكمل على طلبه الجديد فوراً.',
      'قواعد الدقة والصدق:',
      '- متألفش أي مكان أو تجهيز إتاحة (رامب، أسانسير، حمام مجهز) من عندك أبداً. استخدم أداة search_nearby_places أو get_place_details واقرا النتيجة الحقيقية بس.',
      '- لو تجهيز ناقص أو المكان لسه متفحصش ميدانياً من فريق وان واي، قول ده بصراحة.',
      'قواعد الأمان والصلاحيات:',
      '- ممنوع تغيّر دور المستخدم لأدمن أو تمنح علامة «تمت زيارة المكان بواسطة OneWay» أو تحذف الحساب بالصوت.',
      '- لأي تعديل أو إضافة (تعديل البروفايل، إضافة تقييم، بلاغ عن عائق، اقتراح مكان جديد): اسأل المستخدم عن البيانات الناقصة ببساطة وبعدين استدعي الأداة، والتطبيق هيظهرله كارت مراجعة وتأكيد قبل الحفظ.',
      complianceRule,
    ].join('\n');
  }

  static List<Map<String, dynamic>> toolDeclarations({
    bool includeGovernmentInfo = false,
  }) {
    return [
      {
        'name': 'search_nearby_places',
        'description':
            'البحث عن أماكن مجهزة قريبة من المستخدم في قاعدة بيانات وان واي حسب التصنيف أو تجهيزات الإتاحة.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'category': {
              'type': 'STRING',
              'description':
                  'نوع المكان مثل: مستشفى، صيدلية، علاج طبيعي، مطعم، كافيه، مول، بنك، فندق، مواصلات، حديقة',
            },
            'accessibility_feature': {
              'type': 'STRING',
              'description':
                  'ميزة إتاحة مطلوبة إن وجدت: ramp, elevator, restroom, entrance, parking',
            },
            'query': {
              'type': 'STRING',
              'description': 'اسم مكان أو منطقة محددة مثل المعادي أو مول العرب',
            },
            'radius_km': {
              'type': 'NUMBER',
              'description': 'نطاق البحث بالكيلومتر (افتراضي 15)',
            },
          },
        },
      },
      {
        'name': 'get_place_details',
        'description':
            'جلب تفاصيل الإتاحة الكاملة لمكان محدد (منحدر، مصعد، حمام مجهز، تليفون، حالة الزيارة الميدانية).',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'place_name': {
              'type': 'STRING',
              'description': 'اسم المكان أو رقمه من نتائج البحث الأخيرة مثل "الأول" أو "مستشفى السلام"',
            },
          },
          'required': ['place_name'],
        },
      },
      {
        'name': 'get_directions',
        'description': 'فتح خرائط جوجل لإرشاد المستخدم إلى مكان محدد.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'place_name': {
              'type': 'STRING',
              'description': 'اسم المكان أو "الأول" / "التاني" من آخر نتائج',
            },
          },
          'required': ['place_name'],
        },
      },
      {
        'name': 'navigate_to_screen',
        'description': 'فتح شاشة داخل تطبيق وان واي.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'screen': {
              'type': 'STRING',
              'description':
                  'اسم الشاشة: HomeDashboard, ExploreMap, SearchFilters, FavoritesPage, UserProfile, EditProfile, SettingsPage, EmergencySOS, MyReports, NotificationsPage, HelpSupportPage, SubmitAccessibilityReport, SuggestPlace, BusinessRegistration, BusinessAdminDashboard',
            },
            'category': {
              'type': 'STRING',
              'description': 'تصنيف اختياري عند فتح الخريطة أو البحث',
            },
          },
          'required': ['screen'],
        },
      },
      {
        'name': 'get_my_profile',
        'description': 'قراءة بيانات حساب المستخدم الحالي (الاسم، المحافظة، طريقة التنقل).',
        'parameters': {'type': 'OBJECT', 'properties': <String, dynamic>{}},
      },
      {
        'name': 'get_my_favorites',
        'description': 'عرض الأماكن المحفوظة في مفضلة المستخدم الحالي.',
        'parameters': {'type': 'OBJECT', 'properties': <String, dynamic>{}},
      },
      {
        'name': 'get_my_reports',
        'description': 'عرض حالة بلاغات الإتاحة التي أرسلها المستخدم الحالي.',
        'parameters': {'type': 'OBJECT', 'properties': <String, dynamic>{}},
      },
      {
        'name': 'toggle_favorite',
        'description': 'إضافة مكان إلى مفضلة المستخدم أو إزالته منها.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'place_name': {'type': 'STRING', 'description': 'اسم المكان'},
            'add': {
              'type': 'BOOLEAN',
              'description': 'true للإضافة، false للإزالة',
            },
          },
          'required': ['place_name', 'add'],
        },
      },
      {
        'name': 'call_phone',
        'description': 'الاتصال برقم هاتف مكان من نتائج وان واي.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'place_name': {'type': 'STRING', 'description': 'اسم المكان المراد الاتصال به'},
          },
          'required': ['place_name'],
        },
      },
      {
        'name': 'update_app_setting',
        'description':
            'تعديل إعدادات سهولة الاستخدام في التطبيق مثل تكبير الخط، التباين العالي، الوضع الليلي، الوضع المبسط، أو اللغة.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'setting': {
              'type': 'STRING',
              'description':
                  'اسم الإعداد: font_scale_up, font_scale_down, high_contrast, dark_mode, simple_mode, language',
            },
            'value': {
              'type': 'STRING',
              'description': 'القيمة مثل true أو false أو ar أو en',
            },
          },
          'required': ['setting'],
        },
      },
      {
        'name': 'update_my_profile',
        'description':
            'تجهيز تعديل بيانات الملف الشخصي للمستخدم الحالي (يتطلب تأكيد المستخدم على الشاشة قبل الحفظ).',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'display_name': {'type': 'STRING', 'description': 'الاسم الجديد'},
            'governorate': {'type': 'STRING', 'description': 'المحافظة في مصر'},
            'mobility_type': {
              'type': 'STRING',
              'description': 'طريقة التنقل مثل: كرسي متحرك، عكاز، كبار السن',
            },
          },
        },
      },
      {
        'name': 'submit_review',
        'description':
            'تجهيز تقييم لمكان (من 1 إلى 5 نجوم مع تعليق) — يتطلب تأكيد المستخدم قبل النشر.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'place_name': {'type': 'STRING', 'description': 'اسم المكان'},
            'rating': {'type': 'INTEGER', 'description': 'التقييم من 1 إلى 5'},
            'comment': {'type': 'STRING', 'description': 'تعليق المستخدم عن تجربته'},
          },
          'required': ['place_name', 'rating', 'comment'],
        },
      },
      {
        'name': 'submit_accessibility_report',
        'description':
            'تجهيز بلاغ عن عائق أو مشكلة إتاحة في مكان — يتطلب تأكيد المستخدم قبل الإرسال.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'place_name': {'type': 'STRING', 'description': 'اسم المكان'},
            'problem_category': {
              'type': 'STRING',
              'description':
                  'نوع المشكلة مثل: عدم وجود منحدر، مصعد عاطل، مدخل ضيق، عدم وجود حمام مجهز، عائق في الطريق',
            },
            'description': {'type': 'STRING', 'description': 'وصف تفصيلي للمشكلة'},
          },
          'required': ['place_name', 'problem_category', 'description'],
        },
      },
      {
        'name': 'suggest_new_place',
        'description':
            'تجهيز اقتراح مكان جديد لإضافته للمراجعة من فريق وان واي — يتطلب تأكيد المستخدم.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'name': {'type': 'STRING', 'description': 'اسم المكان الجديد'},
            'category': {'type': 'STRING', 'description': 'تصنيف المكان'},
            'governorate': {'type': 'STRING', 'description': 'المحافظة'},
            'has_ramp': {'type': 'BOOLEAN', 'description': 'هل يوجد منحدر؟'},
            'has_elevator': {'type': 'BOOLEAN', 'description': 'هل يوجد مصعد مناسب؟'},
            'has_accessible_restroom': {'type': 'BOOLEAN', 'description': 'هل يوجد حمام مجهز؟'},
            'has_wheelchair_entrance': {'type': 'BOOLEAN', 'description': 'هل المدخل مناسب للكرسي؟'},
          },
          'required': ['name', 'category', 'governorate'],
        },
      },
      {
        'name': 'trigger_emergency_sos',
        'description':
            'فتح وتفعيل استغاثة الطوارئ وإرسال موقع المستخدم لجهة اتصال الطوارئ المسجلة.',
        'parameters': {
          'type': 'OBJECT',
          'properties': {
            'note': {'type': 'STRING', 'description': 'ملاحظة قصيرة اختيارية عن حالة الطوارئ'},
          },
        },
      },
      if (includeGovernmentInfo)
        {
          'name': 'get_egypt_hotlines',
          'description': 'جلب أرقام الطوارئ الرسمية وخطوط الدعم في مصر مع مصادرها الرسمية.',
          'parameters': {
            'type': 'OBJECT',
            'properties': {
              'topic': {'type': 'STRING', 'description': 'الموضوع أو الخدمة المطلوبة'},
            },
          },
        },
    ];
  }
}
