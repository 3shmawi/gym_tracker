import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_controller.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_view.dart';
import 'package:gym_tracker/features/announcements/presentation/news_push_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import '../fakes.dart';

final AppLocalizations l10nAr = lookupAppLocalizations(const Locale('ar'));

Widget view(
  AsyncValue<NewsLoad> state, {
  VoidCallback? onRetry,
  NewsPushPanel panel = NewsPushPanel.none,
  bool busy = false,
  NewsPushNotice? notice,
  VoidCallback? onEnable,
  VoidCallback? onDisable,
}) => AnnouncementsView(
  state: state,
  now: sampleNow,
  onRetry: onRetry ?? () {},
  pushPanel: panel,
  pushBusy: busy,
  pushNotice: notice,
  onEnablePush: onEnable,
  onDisablePush: onDisable,
);

final AsyncData<NewsLoad> _loaded = AsyncData(
  NewsLoad(
    items: [
      news('a'),
      news(
        'b',
        title: 'عرض الصيف',
        body: 'خصم ٢٠٪ على التجديد حتى آخر الشهر.',
        at: DateTime(2026, 12, 13, 10),
      ),
      news(
        'c',
        title: 'New classes',
        body: '<b>not bold</b> https://example.com stays plain text.',
        at: DateTime(2026, 11, 2, 10),
      ),
      news('d', at: DateTime(2025, 6, 2, 10)),
    ],
  ),
);

void main() {
  group(AnnouncementsView, () {
    testWidgets('shows each item with a relative date', (tester) async {
      await tester.pumpApp(view(_loaded));
      expect(find.text(l10nEn.newsTitle), findsOneWidget);
      expect(find.text('Closed on Friday'), findsNWidgets(2));
      expect(find.text(l10nEn.newsToday), findsOneWidget);
      expect(find.text(l10nEn.newsYesterday), findsOneWidget);
      expect(find.text('Nov 2'), findsOneWidget);
      expect(find.text('Jun 2, 2025'), findsOneWidget);
    });

    testWidgets('text is plain: no markup, no link', (tester) async {
      await tester.pumpApp(view(_loaded));
      expect(
        find.text('<b>not bold</b> https://example.com stays plain text.'),
        findsOneWidget,
      );
      expect(find.byType(RichText), findsWidgets);
      expect(find.byType(GestureDetector), findsNothing);
    });

    testWidgets('empty', (tester) async {
      await tester.pumpApp(view(const AsyncData(NewsLoad(items: []))));
      expect(find.byKey(const Key('news_empty')), findsOneWidget);
      expect(find.text(l10nEn.newsEmptyTitle), findsOneWidget);
    });

    testWidgets('offline copy shows the note', (tester) async {
      await tester.pumpApp(
        view(AsyncData(NewsLoad(items: [news('a')], fromMemory: true))),
      );
      expect(find.byKey(const Key('news_offline')), findsOneWidget);
    });

    testWidgets('error offers a retry', (tester) async {
      var retried = 0;
      await tester.pumpApp(
        view(
          const AsyncError(NetworkFailure(), StackTrace.empty),
          onRetry: () => retried++,
        ),
      );
      await tester.tap(find.text(l10nEn.retry));
      expect(retried, 1);
    });

    testWidgets('loading', (tester) async {
      await tester.pumpApp(view(const AsyncLoading()));
      expect(find.byType(LoadingView), findsOneWidget);
    });

    group('notifications', () {
      testWidgets('nothing shows without an offer', (tester) async {
        await tester.pumpApp(view(_loaded));
        expect(find.byKey(const Key('news_push_offer')), findsNothing);
        expect(find.byKey(const Key('news_push_on')), findsNothing);
      });

      testWidgets('the offer asks, and says what it does', (tester) async {
        var enabled = 0;
        await tester.pumpApp(
          view(_loaded, panel: NewsPushPanel.offer, onEnable: () => enabled++),
        );
        expect(find.text(l10nEn.newsPushOfferDetail), findsOneWidget);
        await tester.tap(find.byKey(const Key('news_push_enable')));
        expect(enabled, 1);
      });

      testWidgets('the offer also shows above the empty state', (tester) async {
        await tester.pumpApp(
          view(
            const AsyncData(NewsLoad(items: [])),
            panel: NewsPushPanel.offer,
          ),
        );
        expect(find.byKey(const Key('news_push_offer')), findsOneWidget);
        expect(find.byKey(const Key('news_empty')), findsOneWidget);
      });

      testWidgets('a busy offer cannot be tapped twice', (tester) async {
        var enabled = 0;
        await tester.pumpApp(
          view(
            _loaded,
            panel: NewsPushPanel.offer,
            busy: true,
            onEnable: () => enabled++,
          ),
        );
        await tester.tap(find.byKey(const Key('news_push_enable')));
        expect(enabled, 0);
      });

      testWidgets('a "no" and a failure say why', (tester) async {
        await tester.pumpApp(
          view(
            _loaded,
            panel: NewsPushPanel.offer,
            notice: NewsPushNotice.denied,
          ),
        );
        expect(find.text(l10nEn.newsPushDenied), findsOneWidget);
        await tester.pumpApp(
          view(
            _loaded,
            panel: NewsPushPanel.offer,
            notice: NewsPushNotice.failed,
          ),
        );
        expect(find.text(l10nEn.newsPushFailed), findsOneWidget);
      });

      testWidgets('on: a quiet line with a way to turn it off', (tester) async {
        var disabled = 0;
        await tester.pumpApp(
          view(_loaded, panel: NewsPushPanel.on, onDisable: () => disabled++),
        );
        expect(find.text(l10nEn.newsPushOn), findsOneWidget);
        expect(find.byKey(const Key('news_push_offer')), findsNothing);
        await tester.tap(find.byKey(const Key('news_push_off')));
        expect(disabled, 1);
      });

      testWidgets('Arabic renders both', (tester) async {
        await tester.pumpApp(
          view(_loaded, panel: NewsPushPanel.offer),
          locale: const Locale('ar'),
        );
        expect(find.text(l10nAr.newsPushOffer), findsOneWidget);
        await tester.pumpApp(
          view(_loaded, panel: NewsPushPanel.on),
          locale: const Locale('ar'),
        );
        expect(find.text(l10nAr.newsPushOn), findsOneWidget);
      });
    });

    testWidgets('Arabic renders', (tester) async {
      await tester.pumpApp(view(_loaded), locale: const Locale('ar'));
      expect(find.text('عرض الصيف'), findsOneWidget);
    });
  });

  screensUiTests({
    'gym_news': () => view(_loaded),
    'gym_news_empty': () => view(const AsyncData(NewsLoad(items: []))),
    'gym_news_error': () =>
        view(const AsyncError(NetworkFailure(), StackTrace.empty)),
    'gym_news_push_offer': () => view(_loaded, panel: NewsPushPanel.offer),
    'gym_news_push_denied': () => view(
      _loaded,
      panel: NewsPushPanel.offer,
      notice: NewsPushNotice.denied,
    ),
    'gym_news_push_on': () => view(_loaded, panel: NewsPushPanel.on),
  });
}
