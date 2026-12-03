import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '/l10n/app_strings.dart';

/// Official Egyptian government source for information shown in the app.
///
/// Google Play's Misleading Claims policy requires every piece of government
/// information to link to its original official source. All URLs were checked
/// to load and to belong to the named body (2026-12-03).
class OfficialSource {
  const OfficialSource({
    required this.nameAr,
    required this.nameEn,
    required this.url,
  });

  final String nameAr;
  final String nameEn;
  final String url;

  /// Host shown next to the name, e.g. "moss.gov.eg".
  String get host => Uri.parse(url).host.replaceFirst('www.', '');

  static const moss = OfficialSource(
    nameAr: 'وزارة التضامن الاجتماعي',
    nameEn: 'Ministry of Social Solidarity',
    url: 'https://www.moss.gov.eg/',
  );
  static const mohp = OfficialSource(
    nameAr: 'وزارة الصحة والسكان',
    nameEn: 'Ministry of Health and Population',
    url: 'https://www.mohp.gov.eg/',
  );
  static const ncpd = OfficialSource(
    nameAr: 'المجلس القومي للأشخاص ذوي الإعاقة',
    nameEn: 'National Council for Persons with Disabilities',
    url: 'https://ncpd.gov.eg/',
  );
  static const law10of2018 = OfficialSource(
    nameAr: 'نص قانون حقوق الأشخاص ذوي الإعاقة رقم 10 لسنة 2018',
    nameEn: 'Text of Law No. 10 of 2018 (Rights of Persons with Disabilities)',
    url:
        'https://ncpd.gov.eg/%d9%82%d8%a7%d9%86%d9%88%d9%86-%d8%ad%d9%82%d9%88%d9%82-%d8%a7%d9%84%d8%a3%d8%b4%d8%ae%d8%a7%d8%b5-%d8%b0%d9%88%d9%8a-%d8%a7%d9%84%d8%a5%d8%b9%d8%a7%d9%82%d8%a9/',
  );
  static const moi = OfficialSource(
    nameAr: 'وزارة الداخلية',
    nameEn: 'Ministry of Interior',
    url: 'https://www.moi.gov.eg/',
  );
  static const customs = OfficialSource(
    nameAr: 'مصلحة الجمارك المصرية',
    nameEn: 'Egyptian Customs Authority',
    url: 'https://www.customs.gov.eg/',
  );
  static const nat = OfficialSource(
    nameAr: 'الهيئة القومية للأنفاق (مترو الأنفاق)',
    nameEn: 'National Authority for Tunnels (Cairo Metro)',
    url: 'https://www.nat.gov.eg/',
  );
  static const shakwa = OfficialSource(
    nameAr: 'منظومة الشكاوى الحكومية الموحدة',
    nameEn: 'Unified Government Complaints System',
    url: 'https://www.shakwa.eg/',
  );

  /// Every source the app cites, for the "official sources" list.
  static const all = [moss, mohp, ncpd, law10of2018, moi, customs, nat, shakwa];
}

Future<void> openOfficialSource(BuildContext context, OfficialSource source) async {
  try {
    final ok = await launchUrl(
      Uri.parse(source.url),
      mode: LaunchMode.externalApplication,
    );
    if (!ok) throw Exception('launch failed');
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(S.t(context, 'تعذر فتح الرابط: ${source.url}',
              'Could not open: ${source.url}')),
        ),
      );
    }
  }
}

/// "Official source: NAME (HOST)" links under a piece of government
/// information.
class OfficialSourceLinks extends StatelessWidget {
  const OfficialSourceLinks({super.key, required this.sources});

  final List<OfficialSource> sources;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          S.t(context, 'المصدر الرسمي:', 'Official source:'),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        for (final s in sources)
          InkWell(
            key: ValueKey('official_source_${s.url}'),
            onTap: () => openOfficialSource(context, s),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(Icons.open_in_new_rounded, size: 16, color: color),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${S.t(context, s.nameAr, s.nameEn)} (${s.host})',
                      style: TextStyle(
                        color: color,
                        fontSize: 13,
                        decoration: TextDecoration.underline,
                        decorationColor: color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Clear statement that ONEWAY is not a government app.
class GovernmentDisclaimerCard extends StatelessWidget {
  const GovernmentDisclaimerCard({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const Key('government_disclaimer'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              S.t(
                context,
                'ONEWAY تطبيق مستقل ولا يمثل أي جهة حكومية ولا يتبعها. المعلومات الحكومية هنا للإرشاد فقط ومنقولة من المواقع الرسمية المذكورة تحت كل قسم؛ راجع المصدر الرسمي دائماً لأحدث الشروط والإجراءات.',
                'ONEWAY is an independent app and does not represent, and is not affiliated with, any government entity. Government information here is for guidance only and comes from the official websites linked under each section; always check the official source for the latest rules and procedures.',
              ),
              style: const TextStyle(fontSize: 13, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}
