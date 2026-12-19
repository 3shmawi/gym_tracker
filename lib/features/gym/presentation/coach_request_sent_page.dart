import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/gym/domain/usecases/coaching_usecases.dart';
import 'package:gym_tracker/features/gym/presentation/coach_request_sent_view.dart';
import 'package:gym_tracker/features/gym/presentation/gym_brand.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/join_controller.dart';

/// `/join/requested`: shown right after a coach link sent a join request.
/// Opened any other way (a link, a restored screen) there is nothing to show
/// and it goes home.
class CoachRequestSentPage extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<CoachRequestSentPage> createState() =>
      _CoachRequestSentPageState();
}

class _CoachRequestSentPageState extends ConsumerState<CoachRequestSentPage> {
  var _saving = false;
  var _saved = false;
  AppFailure? _failure;

  /// The name the app already knows: the first name the person has in any of
  /// their memberships.
  String get _knownName =>
      ref
          .read(gymControllerProvider)
          .value
          ?.memberships
          .map((m) => m.displayName)
          .whereType<String>()
          .map((n) => n.trim())
          .where((n) => n.isNotEmpty)
          .firstOrNull ??
      '';

  Future<void> _save(String requestId, String name) async {
    setState(() {
      _saving = true;
      _failure = null;
      _saved = false;
    });
    final result = await SetCoachRequestName(ref.read(gymRepositoryProvider))(
      requestId,
      name,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      switch (result) {
        case Success():
          _saved = true;
        case Failed(:final failure):
          _failure = failure;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(joinControllerProvider);
    if (state is! JoinRequested) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) context.go(AppRoutes.home);
      });
      return const SizedBox.shrink();
    }
    final request = state.request;
    return CoachRequestSentView(
      request: request,
      initialName: _knownName,
      saving: _saving,
      saved: _saved,
      failure: _failure,
      color: ref.watch(gymBrandColoursEnabledProvider)
          ? gymTileColor(request.brandColor)
          : null,
      onEdited: () {
        if (_saved || _failure != null) {
          setState(() {
            _saved = false;
            _failure = null;
          });
        }
      },
      onSaveName: (name) => unawaited(_save(request.requestId, name)),
      onDone: () {
        ref.read(joinControllerProvider.notifier).reset();
        context.go(AppRoutes.home);
      },
    );
  }
}
