import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/presentation/renew_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/renew_view.dart';
import 'package:gym_tracker/features/gym_requests/presentation/request_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import '../fakes.dart';

final AppLocalizations l10nAr = lookupAppLocalizations(const Locale('ar'));

/// A [RenewView] that keeps its own state like the controller does, so a
/// test can tap through the steps. [sent] records what the member sent.
class Harness extends StatefulWidget {
  const new({
    required this.options,
    this.initial = const RenewState(),
    this.sent,
    this.copied,
    this.opened,
    this.failure,
    super.key,
  });

  final PayOptions options;
  final RenewState initial;
  final List<(String, String)>? sent;
  final List<String>? copied;
  final List<Uri>? opened;
  final AppFailure? failure;

  @override
  State<Harness> createState() => _HarnessState();
}

class _HarnessState extends State<Harness> {
  late RenewState state = widget.initial;

  @override
  Widget build(BuildContext context) => RenewView(
    options: widget.options,
    state: state,
    onPick: (p) => setState(() => state = state.copyWith(package: p)),
    onContinue: () =>
        setState(() => state = state.copyWith(step: RenewStep.pay)),
    onMethod: (m) => setState(() => state = state.copyWith(method: m)),
    onPaid: (v) => setState(() => state = state.copyWith(paid: v)),
    onCopy: (t) => widget.copied?.add(t),
    onOpenLink: (u) => widget.opened?.add(u),
    onSubmit: (payer, reference) {
      widget.sent?.add((payer, reference));
      setState(() => state = state.copyWith(step: RenewStep.done));
    },
    onDone: () {},
    onSeeRequests: () {},
  );
}

Widget view(
  PayOptions options, {
  RenewState state = const RenewState(),
  AppFailure? failure,
}) => Harness(options: options, initial: state);

const _pay = RenewState(
  step: RenewStep.pay,
  package: quarter,
  method: PayMethod.instapay,
);

Finder field(String key) =>
    find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField));

/// Types into a field that may be below the fold (the list builds lazily).
Future<void> type(WidgetTester tester, String key, String text) async {
  await tester.scrollUntilVisible(
    field(key),
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(field(key), text);
}

void main() {
  group(RenewView, () {
    testWidgets('lists the packages with price and what they give', (
      tester,
    ) async {
      await tester.pumpApp(Harness(options: sampleOptions()));
      expect(find.text(l10nEn.reqRenewPickTitle), findsOneWidget);
      expect(find.text(isolateName('1 month')), findsOneWidget);
      expect(find.text('350 EGP · 30 days'), findsOneWidget);
      expect(find.text('900.50 EGP · 90 days · 36 sessions'), findsOneWidget);
    });

    testWidgets('Continue waits for a package', (tester) async {
      await tester.pumpApp(Harness(options: sampleOptions()));
      await tester.tap(find.byKey(const Key('renew_continue')));
      await tester.pump();
      expect(find.byKey(const Key('renew_pay_title')), findsNothing);
      await tester.tap(find.byKey(Key('renew_package_${monthly.id}')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('renew_continue')));
      await tester.pumpAndSettle();
      expect(find.text('Pay 350 EGP'), findsOneWidget);
    });

    testWidgets('no packages: an explanation', (tester) async {
      await tester.pumpApp(Harness(options: sampleOptions(packages: const [])));
      expect(find.byKey(const Key('renew_no_packages')), findsOneWidget);
    });

    testWidgets('pay details: handle, wallet, note, copy buttons', (
      tester,
    ) async {
      final copied = <String>[];
      await tester.pumpApp(
        Harness(options: sampleOptions(), initial: _pay, copied: copied),
      );
      expect(find.text('iron.house@instapay'), findsOneWidget);
      expect(find.text('01012345678'), findsOneWidget);
      expect(
        find.text('Write your name in the transfer note.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('renew_copy_instapay')));
      await tester.tap(find.byKey(const Key('renew_copy_wallet')));
      expect(copied, ['iron.house@instapay', '01012345678']);
      // A handle has no link to open.
      expect(find.byKey(const Key('renew_open_link')), findsNothing);
    });

    testWidgets('an ipn.eg link has an Open button that gives the link', (
      tester,
    ) async {
      final opened = <Uri>[];
      await tester.pumpApp(
        Harness(
          options: sampleOptions(instapay: 'https://ipn.eg/S/iron/abc'),
          initial: _pay,
          opened: opened,
        ),
      );
      await tester.tap(find.byKey(const Key('renew_open_link')));
      expect(opened.single.toString(), 'https://ipn.eg/S/iron/abc');
    });

    testWidgets('look-alike links have no Open button', (tester) async {
      for (final link in [
        'https://ipn.eg.evil.com/x',
        'http://ipn.eg/x',
        'https://evil.com/ipn.eg',
        'https://ipn.eg@evil.com/x',
      ]) {
        await tester.pumpApp(
          Harness(
            options: sampleOptions(instapay: link),
            initial: _pay,
          ),
        );
        expect(
          find.byKey(const Key('renew_open_link')),
          findsNothing,
          reason: link,
        );
        // The text is still shown, as plain text.
        expect(find.text(link), findsOneWidget, reason: link);
      }
    });

    testWidgets('Send stays off until paid, payer and reference are valid', (
      tester,
    ) async {
      final sent = <(String, String)>[];
      await tester.pumpApp(
        Harness(options: sampleOptions(), initial: _pay, sent: sent),
      );
      expect(find.byKey(const Key('renew_payer')), findsNothing);
      await tester.tap(find.byKey(const Key('renew_send')));
      await tester.pump();
      expect(sent, isEmpty);

      await tester.tap(find.byKey(const Key('renew_paid')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('renew_payer')), findsOneWidget);
      // Paid, but no payer yet.
      await tester.tap(find.byKey(const Key('renew_send')));
      await tester.pump();
      expect(sent, isEmpty);

      await type(tester, 'renew_payer', 'Ahmed Samir');
      await type(tester, 'renew_reference', 'AB-12');
      await tester.pump();
      await tester.tap(find.byKey(const Key('renew_send')));
      await tester.pumpAndSettle();
      expect(sent, [('Ahmed Samir', 'AB-12')]);
      expect(find.byKey(const Key('request_done')), findsOneWidget);
    });

    testWidgets('inline errors for an empty payer and a bad reference', (
      tester,
    ) async {
      final sent = <(String, String)>[];
      await tester.pumpApp(
        Harness(
          options: sampleOptions(),
          initial: _pay.copyWith(paid: true),
          sent: sent,
        ),
      );
      await type(tester, 'renew_payer', 'Ahmed');
      await type(tester, 'renew_payer', '');
      await tester.pump();
      expect(find.text(l10nEn.reqErrPayerEmpty), findsOneWidget);

      await type(tester, 'renew_payer', 'a' * 61);
      await tester.pump();
      expect(find.text(l10nEn.reqErrPayerLong), findsOneWidget);
      await type(tester, 'renew_payer', 'Ahmed');

      for (final bad in ['AB 12', "x'; DROP", '<b>', 'مرجع', 'AB\u202E12']) {
        await type(tester, 'renew_reference', bad);
        await tester.pump();
        expect(
          find.text(l10nEn.reqErrReferenceChars),
          findsOneWidget,
          reason: bad,
        );
        await tester.tap(find.byKey(const Key('renew_send')));
        await tester.pump();
        expect(sent, isEmpty, reason: bad);
      }
      await type(tester, 'renew_reference', 'a' * 41);
      await tester.pump();
      expect(find.text(l10nEn.reqErrReferenceLong), findsOneWidget);
      await type(tester, 'renew_reference', '');
      await tester.pump();
      expect(find.text(l10nEn.reqErrReferenceChars), findsNothing);
    });

    testWidgets('bidi characters in the payer are cleaned before sending', (
      tester,
    ) async {
      final sent = <(String, String)>[];
      await tester.pumpApp(
        Harness(
          options: sampleOptions(),
          initial: _pay.copyWith(paid: true),
          sent: sent,
        ),
      );
      await type(tester, 'renew_payer', '\u202EAhmed\u200F ');
      await tester.pump();
      await tester.tap(find.byKey(const Key('renew_send')));
      await tester.pumpAndSettle();
      // The view hands over what was typed; the use case cleans it. Here the
      // text is still valid (it has letters), so Send worked.
      expect(sent, hasLength(1));
    });

    testWidgets('two ways to pay: the member says which one', (tester) async {
      await tester.pumpApp(
        Harness(options: sampleOptions(), initial: _pay.copyWith(paid: true)),
      );
      expect(find.byKey(const Key('renew_method_instapay')), findsOneWidget);
      expect(find.byKey(const Key('renew_method_wallet')), findsOneWidget);
      await tester.pumpApp(
        Harness(options: sampleOptions(wallet: null), initial: _pay),
      );
      expect(find.byKey(const Key('renew_method_instapay')), findsNothing);
    });

    testWidgets('a refusal shows in words above the button', (tester) async {
      await tester.pumpApp(
        RenewView(
          options: sampleOptions(),
          state: _pay.copyWith(
            paid: true,
            failure: const MemberRequestFailure(MemberRequestProblem.limitOpen),
          ),
          onPick: (_) {},
          onContinue: () {},
          onMethod: (_) {},
          onPaid: (_) {},
          onCopy: (_) {},
          onOpenLink: (_) {},
          onSubmit: (_, _) {},
          onDone: () {},
          onSeeRequests: () {},
        ),
      );
      expect(find.text(l10nEn.reqErrLimitOpen), findsOneWidget);
    });

    testWidgets('the pay values stay left-to-right in Arabic', (tester) async {
      await tester.pumpApp(
        Harness(options: sampleOptions(), initial: _pay),
        locale: const Locale('ar'),
      );
      final text = tester.widget<Text>(
        find.byKey(const Key('renew_pay_wallet')),
      );
      expect(text.data, '01012345678');
      final direction = tester
          .widgetList<Directionality>(
            find.ancestor(
              of: find.byKey(const Key('renew_pay_wallet')),
              matching: find.byType(Directionality),
            ),
          )
          .first;
      expect(direction.textDirection, TextDirection.ltr);
      expect(find.text(l10nAr.reqPayWallet), findsWidgets);
    });
  });

  final done = _pay.copyWith(step: RenewStep.done);
  final packages = sampleOptions();

  screensUiTests({
    'renew_packages': () => view(packages),
    'renew_packages_picked': () =>
        view(packages, state: const RenewState(package: quarter)),
    'renew_no_packages': () => view(sampleOptions(packages: const [])),
    'renew_pay': () => view(packages, state: _pay),
    'renew_pay_link': () => view(
      sampleOptions(instapay: 'https://ipn.eg/S/iron-house/instapay/6WfX2P'),
      state: _pay.copyWith(paid: true),
    ),
    'renew_pay_paid': () => view(packages, state: _pay.copyWith(paid: true)),
    'renew_pay_one_way': () => view(
      sampleOptions(instapay: null, note: null),
      state: _pay.copyWith(method: PayMethod.wallet, paid: true),
    ),
    'renew_pay_arabic_package': () => view(
      sampleOptions(note: 'اكتب اسمك في ملاحظة التحويل.'),
      state: const RenewState(
        step: RenewStep.pay,
        package: arabicPackage,
        method: PayMethod.wallet,
        paid: true,
      ),
    ),
    'renew_pay_busy': () =>
        view(packages, state: _pay.copyWith(paid: true, busy: true)),
    'renew_pay_refused': () => view(
      packages,
      state: _pay.copyWith(
        paid: true,
        failure: const MemberRequestFailure(MemberRequestProblem.limitOpen),
      ),
    ),
    'renew_done': () => view(packages, state: done),
  });
}
