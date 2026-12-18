import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/link_guard.dart';
import 'package:gym_tracker/core/router/route_return.dart';
import 'package:gym_tracker/core/screen_brightness/screen_brightness_control.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_controller.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_page.dart';
import 'package:gym_tracker/features/gym_card/presentation/reminders_sync.dart';
import 'package:gym_tracker/features/gym_requests/presentation/freeze_page.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/renew_page.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/profile/card`: the member's gym card. Full brightness while it shows,
/// put back when the member leaves it, goes to the check-in scanner or
/// leaves the app.
class GymCardPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<GymCardPage> createState() => _GymCardPageState();
}

class _GymCardPageState extends ConsumerState<GymCardPage>
    with WidgetsBindingObserver, IgnoresLinks, RefreshOnReturn {
  late final ScreenBrightnessControl _brightness;

  /// A card is on screen (and nothing covers it).
  var _wanted = false;
  var _raised = false;

  @override
  void initState() {
    super.initState();
    _brightness = ref.read(screenBrightnessProvider);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _wanted = false;
    _apply();
    super.dispose();
  }

  /// Back from the renew, freeze, requests, link or check-in screen: the
  /// card may have changed. Silent: the card stays until the answer.
  @override
  void onReturned() =>
      unawaited(ref.read(gymCardControllerProvider.notifier).refresh());

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Leaving the app must not leave the screen at full brightness.
    if (state == AppLifecycleState.resumed) {
      _apply();
    } else if (_raised) {
      _raised = false;
      unawaited(_brightness.restore());
    }
  }

  void _want({required bool on}) {
    _wanted = on;
    _apply();
  }

  void _apply() {
    if (_wanted && !_raised) {
      _raised = true;
      unawaited(_brightness.raise());
    } else if (!_wanted && _raised) {
      _raised = false;
      unawaited(_brightness.restore());
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(gymCardControllerProvider);
    final gym = ref.watch(cardGymProvider);
    final session = ref.watch(accountSessionProvider);
    ref.listen(gymCardControllerProvider, (_, next) {
      final load = next.value;
      final linked = load?.isLinked ?? false;
      _want(on: linked);
      final card = load?.card;
      // The phone's old copy changes nothing: only a card the server just
      // sent can move the reminders.
      if (card != null && !(load?.fromCache ?? true)) {
        unawaited(
          syncGymCardReminders(
            reminders: ref.read(gymCardRemindersProvider),
            card: card,
            l10n: context.l10n,
            now: ref.read(clockProvider)(),
          ),
        );
      }
    });
    final controller = ref.read(gymCardControllerProvider.notifier);
    // The two requests: the flag, and what the gym allows (the server's
    // answer; nothing shows while it is unknown or unreachable).
    final options = ref.watch(payOptionsProvider).value;
    final canRenew = options?.canRenew ?? false;
    final canFreeze = options?.freezeEnabled ?? false;
    return GymCardView(
      state: state,
      gymName: gym?.name ?? '',
      now: ref.read(clockProvider)(),
      needsEmail: session.isAnonymous,
      onOpenAccount: () => context.go(AppRoutes.profile),
      onRetry: () => unawaited(controller.refresh()),
      onRefresh: controller.refresh,
      onLink: () => unawaited(
        context.push<void>(
          AppRoutes.gymCardLink,
          extra: GymCardLinkPage.fromCard,
        ),
      ),
      onCheckIn: () => unawaited(_checkIn(context)),
      onUnlink: () => unawaited(_unlink(context)),
      requests: canRenew || canFreeze
          ? CardRequestActions(
              onRenew: canRenew
                  ? () => unawaited(_open(context, const RenewPage()))
                  : null,
              onFreeze: canFreeze
                  ? () => unawaited(_open(context, const FreezePage()))
                  : null,
              onMyRequests: () =>
                  unawaited(context.push<void>(AppRoutes.gymCardRequests)),
            )
          : null,
    );
  }

  /// A request flow, over the card (the screen goes back to normal while it
  /// is open, like the scanner).
  Future<void> _open(BuildContext context, Widget page) async {
    final wasWanted = _wanted;
    _want(on: false);
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => page));
    if (mounted) _want(on: wasWanted);
  }

  /// The card is covered by the scanner: the screen goes back to normal
  /// while it is, and to full brightness when the member returns.
  Future<void> _checkIn(BuildContext context) async {
    final wasWanted = _wanted;
    _want(on: false);
    await context.push<void>(AppRoutes.gymCardCheckin);
    if (mounted) _want(on: wasWanted);
  }

  Future<void> _unlink(BuildContext context) async {
    final confirmed = await showUnlinkSheet(context);
    if (!confirmed || !context.mounted) return;
    final result = await ref.read(gymCardControllerProvider.notifier).unlink();
    if (!context.mounted) return;
    if (result case Failed(:final failure)) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(failure.message(context.l10n))));
    }
  }
}

/// "Unlink your gym card?" Returns true to unlink. The safe answer (cancel)
/// is the first button.
Future<bool> showUnlinkSheet(BuildContext context) async {
  final answer = await showAppSheet<bool>(
    context: context,
    builder: (sheet) {
      final l10n = sheet.l10n;
      final palette = sheet.palette;
      return Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          0,
          AppDimens.md,
          AppDimens.md,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppDimens.sm2,
            children: [
              Semantics(
                header: true,
                child: Text(
                  l10n.cardUnlinkTitle,
                  style: AppTextStyles.title.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                l10n.cardUnlinkBody,
                style: AppTextStyles.body.copyWith(
                  color: palette.textSecondary,
                  height: 1.6,
                ),
              ),
              AppPrimaryButton(
                key: const Key('unlink_cancel'),
                label: l10n.commonCancel,
                onPressed: () => Navigator.of(sheet).pop(false),
              ),
              AppDangerButton(
                key: const Key('unlink_confirm'),
                label: l10n.cardUnlinkConfirm,
                onPressed: () => Navigator.of(sheet).pop(true),
              ),
            ],
          ),
        ),
      );
    },
  );
  return answer ?? false;
}
