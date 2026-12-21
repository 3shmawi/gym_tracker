import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_entry.dart';
import 'package:gym_tracker/features/guide/domain/usecases/search_guide.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';

/// What the user typed and the actions that fit it.
class GuideState {
  const new({this.query = '', this.results = const []});

  final String query;
  final List<GuideAction> results;
}

final NotifierProvider<GuideController, GuideState> guideControllerProvider =
    NotifierProvider.autoDispose<GuideController, GuideState>(
      GuideController.new,
    );

class GuideController extends Notifier<GuideState> {
  String _query = '';

  @override
  GuideState build() {
    final entries = ref.watch(guideEntriesProvider);
    final available =
        ref.watch(availableGuideActionsProvider).value ?? const <GuideAction>{};
    return _of(entries, available);
  }

  GuideState _of(List<GuideEntry> entries, Set<GuideAction> available) =>
      GuideState(
        query: _query,
        results: SearchGuide.search(_query, entries, available),
      );

  void setQuery(String query) {
    _query = query;
    state = _of(
      ref.read(guideEntriesProvider),
      ref.read(availableGuideActionsProvider).value ?? const <GuideAction>{},
    );
  }
}
