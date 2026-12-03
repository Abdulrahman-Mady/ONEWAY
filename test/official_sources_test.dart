import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import 'package:one_way_egypt/core/utils/arabic_normalizer.dart';
import 'package:one_way_egypt/features/ai/egypt_knowledge_base.dart';
import 'package:one_way_egypt/features/ai/voice_assistant_models.dart';
import 'package:one_way_egypt/features/guide/egypt_guide_page.dart';
import 'package:one_way_egypt/features/guide/official_sources.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('official sources (Play Misleading Claims policy)', () {
    test('every source is an https official Egyptian government site', () {
      for (final s in OfficialSource.all) {
        final uri = Uri.parse(s.url);
        expect(uri.scheme, 'https', reason: s.url);
        expect(
          uri.host.endsWith('.gov.eg') || uri.host == 'www.shakwa.eg',
          isTrue,
          reason: s.url,
        );
        expect(s.nameAr, isNotEmpty);
        expect(s.nameEn, isNotEmpty);
      }
    });

    testWidgets('guide shows the disclaimer and the official sources',
        (tester) async {
      await tester.pumpWidget(const MaterialApp(home: EgyptGuidePage()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('government_disclaimer')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('official_sources_list')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('official_sources_list')), findsOneWidget);
      expect(find.textContaining('ncpd.gov.eg'), findsWidgets);
      expect(find.textContaining('moss.gov.eg'), findsWidgets);
    });

    List<String> urls(AIResponse r) =>
        r.quickActions.map((a) => a.url).whereType<String>().toList();

    test('assistant hotline answers cite their official source', () {
      final r = EgyptKnowledgeBase.matchHotlineQuery(
        ArabicNormalizer.normalize('ارقام الطوارئ'),
        isEnglish: false,
      )!;
      expect(r.replyText, contains('المصدر الرسمي'));
      expect(r.replyText, contains('لا يمثل أي جهة حكومية'));
      expect(urls(r), containsAll([OfficialSource.mohp.url, OfficialSource.moi.url, OfficialSource.ncpd.url]));
    });

    test('assistant guide answers cite their official source', () {
      final law = EgyptKnowledgeBase.matchGuideQuestion(
        ArabicNormalizer.normalize('ايه حقوقي في قانون 10 لسنة 2018'),
        isEnglish: false,
      )!;
      expect(law.replyText, contains('ncpd.gov.eg'));
      expect(urls(law), contains(OfficialSource.law10of2018.url));

      final card = EgyptKnowledgeBase.matchGuideQuestion(
        ArabicNormalizer.normalize('ازاي اطلع بطاقه الخدمات المتكامله'),
        isEnglish: true,
      )!;
      expect(card.replyText, contains('Official source'));
      expect(urls(card), contains(OfficialSource.moss.url));
    });
  });
}
