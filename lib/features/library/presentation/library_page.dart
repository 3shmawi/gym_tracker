import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/media/cloudinary_url.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/route_up.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';
import 'package:gym_tracker/features/gym/domain/usecases/arrange_gym_picker.dart';
import 'package:gym_tracker/features/gym/presentation/gym_catalog_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/library/domain/entities/library_exercise.dart';
import 'package:gym_tracker/features/library/domain/usecases/search_exercises.dart';
import 'package:gym_tracker/features/library/presentation/library_providers.dart';
import 'package:gym_tracker/features/library/presentation/library_view.dart';
import 'package:gym_tracker/features/library/presentation/widgets/library_feedback.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_flag.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// `/library?day=<dayId>`: pick an exercise for a plan day. A day that isn't
/// in the plan (an old or crafted link) says so; so does a member whose gym
/// keeps the exercises to the captain.
class LibraryPage extends ConsumerStatefulWidget {
  const new({required this.dayId, super.key});

  /// Untrusted: only ever compared with the ids of the member's own plan.
  final String? dayId;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  static const _search = SearchExercises();

  String _query = '';
  MuscleGroup? _muscle;
  Equipment? _equipment;

  @override
  void initState() {
    super.initState();
    unawaited(Analytics.capture('library_opened'));
    // The gym's sections and exercises as they are now: a captain may have
    // changed them since the last read (three small selects).
    unawaited(
      Future.microtask(() {
        if (mounted) ref.invalidate(activeGymCatalogProvider);
      }),
    );
  }

  Future<void> _add(String id, String dayId) async {
    final library = ref.read(exerciseLibraryProvider).byId(id);
    final gym = library == null ? _gymExercise(id) : null;
    final exercise = library?.defaults ?? gym?.toExercise();
    if (exercise == null) return;
    // From a gym section, or from the search results.
    final fromSection = _query.trim().isEmpty;
    final error = await ref
        .read(planEditorControllerProvider.notifier)
        .addLibraryExercise(dayId, exercise);
    if (error == null) {
      // The gym's own exercise: never its id or name.
      if (gym != null) {
        unawaited(
          Analytics.capture('library_gym_exercise_added', {
            if (fromSection) 'from_gym_section': true,
          }),
        );
      }
      return;
    }
    if (!mounted) return;
    showPlanEditError(context, error);
  }

  GymOwnExercise? _gymExercise(String id) =>
      _gymCatalog().exercises.where((e) => e.id == id).firstOrNull;

  /// The gym's own sections and exercises, while the picker shows them: the
  /// flag is on, the member is in a gym and the catalog loaded. Else empty,
  /// and the picker is the library alone.
  GymCatalog _gymCatalog() {
    if (!ref.read(gymExerciseSectionsEnabledProvider) ||
        ref.read(activeMembershipProvider) == null) {
      return GymCatalog.empty;
    }
    return ref.read(activeGymCatalogProvider).value ?? GymCatalog.empty;
  }

  void _writeOwn(String query, String dayId) {
    unawaited(Analytics.capture('library_custom_chosen'));
    unawaited(
      askNewExercise(
        context,
        title: context.l10n.planAddExercise,
        confirmLabel: context.l10n.planAdd,
        askKind: ref.read(cardioEnabledProvider),
        initial: query.trim().isEmpty
            ? null
            : LocalizedName(ar: query, en: query),
        onName: (name, {required cardio}) async {
          final id = await ref
              .read(planEditorControllerProvider.notifier)
              .addExercise(dayId, name, cardio: cardio);
          if (id != null && mounted && context.canPop()) context.pop();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final dayId = widget.dayId;
    final editor = ref.watch(planEditorControllerProvider);
    final plan = editor.value?.plan;
    final day = dayId == null ? null : plan?.dayById(dayId);
    if (editor.isLoading || editor.hasError || day == null) {
      return AppScaffold(
        title: l10n.libraryTitle,
        body: switch (editor) {
          AsyncLoading() => const LoadingView(),
          AsyncError(:final error) => ErrorView(
            failure: error is AppFailure ? error : UnknownFailure(error),
            onRetry: () => ref.invalidate(planEditorControllerProvider),
          ),
          _ => EmptyView(
            icon: Icons.search_off,
            message: l10n.planDayNotFound,
            action: AppSecondaryButton(
              label: l10n.planBackToPlan,
              onPressed: () => context.backTo(AppRoutes.plan),
            ),
          ),
        },
      );
    }
    final permissions = editor.requireValue.permissions;
    if (!permissions.editStructure) {
      return AppScaffold(
        title: l10n.libraryTitle,
        body: EmptyView(
          icon: Icons.lock_outline,
          message: l10n.planManagedTitle,
          detail: l10n.libraryNotAllowed,
          action: AppSecondaryButton(
            label: l10n.planBackToPlan,
            onPressed: () => context.backTo(AppRoutes.plan),
          ),
        ),
      );
    }
    final catalog =
        ref.watch(gymExerciseSectionsEnabledProvider) &&
            ref.watch(activeMembershipProvider) != null
        ? ref.watch(activeGymCatalogProvider).value ?? GymCatalog.empty
        : GymCatalog.empty;
    // What the gym hid is gone from the whole picker.
    final hidden = catalog.hiddenIds;
    // Without the `cardio` flag nothing offers to add cardio.
    final cardio = ref.watch(cardioEnabledProvider);
    final all = [
      for (final e in ref.watch(exerciseLibraryProvider).all)
        if (!hidden.contains(e.id) && (cardio || !e.defaults.isCardio)) e,
    ];
    final media = ref.watch(activeGymMediaProvider).value;
    final toImage = ref.watch(gymPictureImageProvider);
    // Each exercise's cover (the gym's first picture) as its row tile.
    final covers = <String, ImageProvider>{
      if (media != null)
        for (final id in [
          for (final e in all) e.id,
          for (final e in catalog.exercises) e.id,
        ])
          if (media.picturesFor(id).firstOrNull case final first?)
            id: ?toImage(first.publicId, PictureSize.thumb),
    };
    final searching = _query.trim().isNotEmpty;
    final filtered = searching || _muscle != null || _equipment != null;
    return LibraryView(
      cardio: cardio,
      gymCovers: covers,
      // No filter: the gym's sections. A word typed: the gym's own
      // exercises that match (they have no muscle or equipment to filter).
      gymGroups: filtered ? const [] : arrangeGymPicker(catalog, all),
      gymMatches: searching && _muscle == null && _equipment == null
          ? [
              for (final e in _search.byName(
                catalog.exercises,
                (e) => e.name,
                query: _query,
              ))
                PickerGymExercise(e),
            ]
          : const [],
      exercises: _search(
        all,
        query: _query,
        muscle: _muscle,
        equipment: _equipment,
      ),
      query: _query,
      muscle: _muscle,
      equipment: _equipment,
      addedIds: {for (final e in day.exercises) e.id},
      dayName: day.name.of(lang),
      onQueryChanged: (q) => setState(() => _query = q),
      onMuscle: (m) => setState(() => _muscle = m),
      onEquipment: (e) => setState(() => _equipment = e),
      onOpen: (id) => unawaited(
        context.push<void>(AppRoutes.libraryExercise(id, dayId: day.id)),
      ),
      onAdd: (id) => unawaited(_add(id, day.id)),
      onWriteOwn: (q) => _writeOwn(q, day.id),
    );
  }
}
