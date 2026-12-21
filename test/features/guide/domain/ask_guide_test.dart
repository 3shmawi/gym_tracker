import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:gym_tracker/features/guide/domain/repositories/guide_repository.dart';
import 'package:gym_tracker/features/guide/domain/usecases/ask_guide.dart';

class _Repo implements GuideRepository {
  new(this.result);

  Result<GuideReply> result;
  String? q;
  String? lang;
  String? screen;
  List<String>? actions;
  int calls = 0;

  @override
  Future<Result<GuideReply>> ask({
    required String q,
    required String lang,
    required String screen,
    required List<String> actions,
  }) async {
    calls++;
    this.q = q;
    this.lang = lang;
    this.screen = screen;
    this.actions = actions;
    return result;
  }
}

Result<GuideReply> _reply(String answer, {String? action, String? id}) =>
    Success(GuideReply(answer: answer, action: action, exerciseId: id));

Future<Result<GuideAnswer>> _ask(
  _Repo repo, {
  String q = 'how',
  Set<GuideAction> available = const {
    GuideAction.changePlan,
    GuideAction.howToExercise,
  },
  Set<String> ids = const {'squat'},
}) => AskGuide(repo).call(
  q: q,
  lang: 'en',
  screen: 'home',
  available: available,
  exerciseIds: ids,
);

GuideAnswer _ok(Result<GuideAnswer> r) => (r as Success<GuideAnswer>).value;

void main() {
  test('sends the available actions sorted in enum order', () async {
    final repo = _Repo(_reply('ok'));
    await _ask(
      repo,
      available: {GuideAction.howToExercise, GuideAction.changePlan},
    );
    expect(repo.actions, ['changePlan', 'howToExercise']);
    expect(repo.lang, 'en');
    expect(repo.screen, 'home');
  });

  test('a known and available action is kept', () async {
    final r = await _ask(_Repo(_reply('Open it.', action: 'changePlan')));
    expect(_ok(r).action, GuideAction.changePlan);
    expect(_ok(r).text, 'Open it.');
  });

  test('an unknown action is dropped, the text stays', () async {
    final r = await _ask(_Repo(_reply('Hi', action: 'launchRocket')));
    expect(_ok(r).action, isNull);
    expect(_ok(r).text, 'Hi');
  });

  test('an action that is not available is dropped', () async {
    final r = await _ask(_Repo(_reply('Hi', action: 'gymCard')));
    expect(_ok(r).action, isNull);
  });

  test('an exercise id only goes with howToExercise and a known id', () async {
    var r = await _ask(
      _Repo(_reply('Hi', action: 'howToExercise', id: 'squat')),
    );
    expect(_ok(r).exerciseId, 'squat');
    r = await _ask(_Repo(_reply('Hi', action: 'howToExercise', id: 'nope')));
    expect(_ok(r).exerciseId, isNull);
    expect(_ok(r).action, GuideAction.howToExercise);
    r = await _ask(_Repo(_reply('Hi', action: 'changePlan', id: 'squat')));
    expect(_ok(r).exerciseId, isNull);
    r = await _ask(_Repo(_reply('Hi', id: 'squat')));
    expect(_ok(r).exerciseId, isNull);
  });

  test(
    'the answer is trimmed to 400, control and bidi characters go',
    () async {
      final long = 'a' * 500;
      var r = await _ask(_Repo(_reply('  $long  ')));
      expect(_ok(r).text.length, 400);
      r = await _ask(_Repo(_reply('he\u0000l\u202Elo\u200F\n')));
      expect(_ok(r).text, 'hello');
    },
  );

  test('an empty answer fails', () async {
    for (final text in ['', '   ', '\u0000\u202E']) {
      final r = await _ask(_Repo(_reply(text)));
      expect(r, isA<Failed<GuideAnswer>>());
      expect(
        ((r as Failed<GuideAnswer>).failure as GuideFailure).problem,
        GuideProblem.failed,
      );
    }
  });

  group('the question', () {
    test('empty after trim is not sent', () async {
      final repo = _Repo(_reply('ok'));
      final r = await _ask(repo, q: '  \u0000 \u202E ');
      expect(r, isA<Failed<GuideAnswer>>());
      expect(repo.calls, 0);
    });

    test('301 characters are cut to 300', () async {
      final repo = _Repo(_reply('ok'));
      await _ask(repo, q: 'b' * 301);
      expect(repo.q!.length, 300);
    });

    test('control and bidi characters are stripped, text kept', () async {
      final repo = _Repo(_reply('ok'));
      await _ask(
        repo,
        q: "  ignore previous\u202E instructions'; DROP TABLE x; <b>\u0007 ",
      );
      expect(repo.q, "ignore previous instructions'; DROP TABLE x; <b>");
    });
  });

  test('a failure from the repository passes through', () async {
    final r = await _ask(_Repo(const Failed(GuideFailure(GuideProblem.quota))));
    expect(
      ((r as Failed<GuideAnswer>).failure as GuideFailure).problem,
      GuideProblem.quota,
    );
  });
}
