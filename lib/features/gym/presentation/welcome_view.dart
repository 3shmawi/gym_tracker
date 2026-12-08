import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/legal/legal_links_row.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/settings/presentation/widgets/settings_tiles.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The first screen: four short intro slides (with Skip), then "How do you
/// want to start?": join a gym or train alone (design: docs/design.md →
/// Onboarding). A language pill at the start of the top bar opens a sheet on
/// every step.
///
/// The choice is two cards (join is the green-outlined one) and a link for
/// people who already have a code. Pure UI.
///
/// No account is made by either card: the account is made only when a code
/// is redeemed.
class WelcomeView extends StatefulWidget {
  const new({
    required this.onJoin,
    required this.onSolo,
    required this.onHaveCode,
    required this.onLocaleChanged,
    this.onHaveAccount,
    this.legalLinks = const [],
    this.showIntro = true,
    this.onIntroSkipped,
    this.initialPage = 0,
    this.gymColor,
    super.key,
  });

  final VoidCallback onJoin;
  final VoidCallback onSolo;
  final VoidCallback onHaveCode;

  /// Another language was picked in the language sheet.
  final ValueChanged<Locale> onLocaleChanged;

  /// "I already have an account": sign in by email code and bring the
  /// training back (behind the `training_backup` flag; hidden while null).
  final VoidCallback? onHaveAccount;

  /// Shown under "By continuing you agree to…": choosing how to start is
  /// agreeing (YouTube API Services Developer Policies III.A).
  final List<LegalLink> legalLinks;

  /// The four intro slides before the choice. Off: only the choice.
  final bool showIntro;

  /// Skip was tapped on this slide (0..3).
  final ValueChanged<int>? onIntroSkipped;

  /// The active gym's colour, if it chose one (null: Azm's green).
  final Color? gymColor;

  /// The page to open on (0..4). For tests and screenshots.
  @visibleForTesting
  final int initialPage;

  @override
  State<WelcomeView> createState() => _WelcomeViewState();
}

class _WelcomeViewState extends State<WelcomeView> {
  static const _slides = 4;

  late final PageController _controller = PageController(
    initialPage: widget.showIntro ? widget.initialPage : 0,
  );
  late int _index = widget.showIntro ? widget.initialPage : 0;

  bool get _onIntro => widget.showIntro && _index < _slides;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _goTo(int page) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpToPage(page);
    } else {
      _controller.animateToPage(
        page,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _pickLanguage() async {
    final l10n = context.l10n;
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    final picked = await showSettingsChoice(
      context: context,
      title: l10n.settingsLanguage,
      choices: [l10n.languageEnglish, l10n.languageArabic],
      selected: isArabic ? 1 : 0,
    );
    if (picked == null || (picked == 1) == isArabic) return;
    widget.onLocaleChanged(Locale(picked == 1 ? 'ar' : 'en'));
  }

  // The onboarding always wears the dark brand look of the approved design
  // (https://claude.ai/artifact/7Vrnv2SzbzXTzxwYtQZ27x), whatever the
  // phone's mode; the language sheet captures it too.
  @override
  Widget build(BuildContext context) => Theme(
    data: AppTheme.of(Brightness.dark, gymColor: widget.gymColor),
    child: Builder(builder: _content),
  );

  Widget _content(BuildContext context) {
    final l10n = context.l10n;
    final brightness = Theme.of(context).brightness;
    final pages = <Widget>[
      if (widget.showIntro) ...[
        _IntroSlide(
          visual: _LogoVisual(brightness: brightness),
          title: l10n.introWelcomeTitle,
          body: l10n.introWelcomeBody,
        ),
        _IntroSlide(
          visual: const _NextWorkoutPreview(),
          title: l10n.introNextTitle,
          body: l10n.introNextBody,
        ),
        _IntroSlide(
          visual: const _LastWeightPreview(),
          title: l10n.introLastTitle,
          body: l10n.introLastBody,
        ),
        _IntroSlide(
          visual: const _GymPreview(),
          title: l10n.intro4Title,
          body: l10n.intro4Body,
        ),
      ],
      _ChoicePage(
        onJoin: widget.onJoin,
        onSolo: widget.onSolo,
        brightness: brightness,
        footer: _choiceLinks(context),
      ),
    ];
    return AppScaffold(
      leading: Center(
        widthFactor: 1,
        child: _LanguagePill(onTap: _pickLanguage),
      ),
      padBottom: false,
      actions: [
        if (_onIntro)
          TextButton(
            key: const Key('welcome_skip'),
            onPressed: () {
              widget.onIntroSkipped?.call(_index);
              _goTo(_slides);
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(0, AppDimens.minTouchTarget),
              foregroundColor: Theme.of(context).colorScheme.primary,
            ),
            child: Text(
              l10n.introSkip,
              style: AppTextStyles.label.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: PageView(
              controller: _controller,
              onPageChanged: (page) => setState(() => _index = page),
              children: pages,
            ),
          ),
          if (_onIntro) _dock(context),
        ],
      ),
    );
  }

  /// Under the two cards, in the same scrolling list.
  List<Widget> _choiceLinks(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return [
      Center(
        child: TextButton(
          key: const Key('welcome_have_code'),
          onPressed: widget.onHaveCode,
          style: TextButton.styleFrom(
            minimumSize: const Size(0, AppDimens.minTouchTarget),
            foregroundColor: Theme.of(context).colorScheme.primary,
          ),
          child: Text(
            l10n.welcomeHaveCode,
            style: AppTextStyles.label.copyWith(
              fontSize: AppDimens.scaled(15),
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
      if (widget.onHaveAccount != null)
        Center(
          child: TextButton(
            key: const Key('welcome_have_account'),
            onPressed: widget.onHaveAccount,
            style: TextButton.styleFrom(
              minimumSize: const Size(0, AppDimens.minTouchTarget),
              foregroundColor: palette.textPrimary,
            ),
            child: Text(
              l10n.backupHaveAccount,
              style: AppTextStyles.label.copyWith(
                fontSize: AppDimens.scaled(15),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      if (widget.legalLinks.isNotEmpty) ...[
        Text(
          l10n.consentByContinuing,
          textAlign: TextAlign.center,
          style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
        ),
        LegalLinksRow(links: widget.legalLinks),
      ],
    ];
  }

  Widget _dock(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          0,
          AppDimens.md,
          AppDimens.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppPageDots(
              count: _slides + 1,
              index: _index,
              semanticLabel: l10n.introStep(_index + 1, _slides + 1),
            ),
            SizedBox(height: AppDimens.sm2),
            SizedBox(
              width: double.infinity,
              child: AppPrimaryButton(
                key: const Key('welcome_next'),
                label: _index == _slides - 1
                    ? l10n.introGetStarted
                    : l10n.introNext,
                onPressed: () => _goTo(_index + 1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The language pill at the start of the top bar: a globe and the other
/// language's name. Opens the language sheet.
class _LanguagePill extends StatelessWidget {
  const new({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    return Semantics(
      button: true,
      label: l10n.welcomeLanguageHint,
      child: ExcludeSemantics(
        child: Tooltip(
          message: l10n.welcomeLanguageHint,
          child: InkWell(
            key: const Key('welcome_language'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(999),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppDimens.minTouchTarget,
              ),
              child: Center(
                widthFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.fillSubtle,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: palette.textTertiary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsetsDirectional.symmetric(
                      horizontal: AppDimens.sm2,
                      vertical: AppDimens.sm,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: AppDimens.xs,
                      children: [
                        Icon(
                          AdaptiveIcons.language(context),
                          size: AppDimens.scaled(18),
                          color: primary,
                        ),
                        Text(
                          isArabic ? l10n.languageEnglish : l10n.languageArabic,
                          style: AppTextStyles.label.copyWith(
                            color: primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One intro slide: a picture, a title and a line. Scrolls (never
/// overflows) with large text on a small phone. The picture is decorative.
class _IntroSlide extends StatelessWidget {
  const new({required this.visual, required this.title, required this.body});

  final Widget visual;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Padding(
            padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Decorative: shrinks (never scrolls off) on a short screen or
                // with large text, so the words stay in view.
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight:
                        constraints.maxHeight *
                        0.5 /
                        MediaQuery.textScalerOf(context).scale(1),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ExcludeSemantics(child: visual),
                  ),
                ),
                SizedBox(height: AppDimens.lg),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: AppTextStyles.headline.copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                SizedBox(height: AppDimens.sm2),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.body.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Slide 1: the logo (plays once) on a soft brand glow.
class _LogoVisual extends StatelessWidget {
  const new({required this.brightness});

  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox.square(
      dimension: AppDimens.scaled(220),
      child: Stack(
        alignment: Alignment.center,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  palette.brand.withValues(alpha: 0.22),
                  palette.brand.withValues(alpha: 0),
                ],
              ),
            ),
            child: const SizedBox.expand(),
          ),
          AzmLogoAnimation(
            size: AppDimens.scaled(166),
            brightness: brightness,
            semanticsLabel: '',
          ),
        ],
      ),
    );
  }
}

/// Slide 2: today's workout, as the app shows it.
class _NextWorkoutPreview extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    final rows = [
      (l10n.previewBench, l10n.previewSets(4, 8)),
      (l10n.previewShoulder, l10n.previewSets(3, 10)),
      (l10n.previewIncline, l10n.previewSets(3, 10)),
      (l10n.previewTriceps, l10n.previewSets(3, 12)),
    ];
    return SizedBox(
      width: AppDimens.scaled(300),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.previewToday(2),
              style: AppTextStyles.caption.copyWith(
                color: primary,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
              ),
            ),
            Text(
              l10n.previewDayName,
              style: AppTextStyles.headline.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w800,
              ),
            ),
            SizedBox(height: AppDimens.xs),
            for (final (i, (name, sets)) in rows.indexed) ...[
              if (i > 0) Divider(height: 1, color: palette.fillSubtle),
              Padding(
                padding: EdgeInsetsDirectional.symmetric(
                  vertical: AppDimens.sm,
                ),
                child: Row(
                  spacing: AppDimens.sm2,
                  children: [
                    SizedBox.square(
                      dimension: AppDimens.scaled(28),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                            AppDimens.scaled(9),
                          ),
                          color: i == 0 ? palette.brand : palette.fillSubtle,
                        ),
                        child: Center(
                          child: Text(
                            '${i + 1}',
                            style: AppTextStyles.caption.copyWith(
                              fontWeight: FontWeight.w700,
                              color: i == 0
                                  ? palette.onBrand
                                  : palette.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        name,
                        style: AppTextStyles.label.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    // Digits keep their order inside Arabic text.
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        sets,
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Slide 3: last time's weight next to today's, and the one-tap log.
class _LastWeightPreview extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: AppDimens.scaled(300),
      child: Column(
        spacing: AppDimens.sm2,
        children: [
          SizedBox(
            width: double.infinity,
            child: AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppDimens.sm,
                children: [
                  Text(
                    l10n.previewSetOf(l10n.previewBench, 2),
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Row(
                    spacing: AppDimens.sm,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l10n.previewLastTime,
                              style: AppTextStyles.caption.copyWith(
                                color: palette.textSecondary,
                              ),
                            ),
                            Text(
                              l10n.previewWeightReps('60', 8),
                              style: AppTextStyles.label.copyWith(
                                color: palette.textSecondary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        AdaptiveIcons.forward(context),
                        color: palette.textSecondary,
                        textDirection: Directionality.of(context),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              l10n.progressToday,
                              style: AppTextStyles.caption.copyWith(
                                color: primary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              l10n.weightKg('62.5'),
                              style: AppTextStyles.numL.copyWith(
                                color: palette.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          Row(
            spacing: AppDimens.sm2,
            children: [
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.planReps,
                      style: AppTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                    Text(
                      '8',
                      style: AppTextStyles.numL.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.brand,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: EdgeInsetsDirectional.symmetric(
                      horizontal: AppDimens.sm2,
                      vertical: AppDimens.sm2,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: AppDimens.xs,
                      children: [
                        Icon(
                          AdaptiveIcons.check(context),
                          size: AppDimens.scaled(18),
                          color: palette.onBrand,
                        ),
                        Flexible(
                          child: Text(
                            l10n.previewLogSet,
                            style: AppTextStyles.label.copyWith(
                              color: palette.onBrand,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          AppBadge(
            label: l10n.previewUp('2.5'),
            tone: AppTone.up,
            icon: AdaptiveIcons.trendUp(context),
          ),
        ],
      ),
    );
  }
}

/// Slide 4: a gym's card: its coach, a plan update and what it adds.
class _GymPreview extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    Widget chip(String label) => DecoratedBox(
      decoration: BoxDecoration(
        color: palette.fillSubtle,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(
          horizontal: AppDimens.sm2,
          vertical: AppDimens.xs,
        ),
        child: Text(
          label,
          style: AppTextStyles.caption.copyWith(
            color: palette.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
    return SizedBox(
      width: AppDimens.scaled(300),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppDimens.sm2,
          children: [
            Row(
              spacing: AppDimens.sm2,
              children: [
                SizedBox.square(
                  dimension: AppDimens.scaled(44),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppDimens.scaled(14)),
                      color: palette.brand,
                    ),
                    child: Center(
                      child: Text(
                        l10n.previewGymInitials,
                        style: AppTextStyles.label.copyWith(
                          color: palette.onBrand,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.previewGymName,
                        style: AppTextStyles.label.copyWith(
                          color: palette.textPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        l10n.previewCaptain,
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(AppDimens.radiusMd),
              ),
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: EdgeInsetsDirectional.all(AppDimens.sm2),
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: l10n.previewPlanUpdated,
                          style: TextStyle(
                            color: primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextSpan(text: ' · ${l10n.previewPlanUpdatedBody}'),
                      ],
                    ),
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
            Wrap(
              spacing: AppDimens.xs,
              runSpacing: AppDimens.xs,
              children: [
                chip(l10n.previewChipPictures),
                chip(l10n.previewChipVideos),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The last page: join a gym or train alone.
class _ChoicePage extends StatelessWidget {
  const new({
    required this.onJoin,
    required this.onSolo,
    required this.brightness,
    required this.footer,
  });

  final VoidCallback onJoin;
  final VoidCallback onSolo;
  final Brightness brightness;
  final List<Widget> footer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ExcludeSemantics(
              child: AzmLogoAnimation(
                size: AppDimens.scaled(84),
                progress: 1,
                brightness: brightness,
              ),
            ),
          ),
          SizedBox(height: AppDimens.sm),
          Semantics(
            header: true,
            child: Text(
              l10n.welcomeTitle,
              textAlign: TextAlign.center,
              style: AppTextStyles.headline.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          SizedBox(height: AppDimens.sm2),
          Text(
            l10n.welcomeSubtitle,
            textAlign: TextAlign.center,
            style: AppTextStyles.body.copyWith(color: palette.textSecondary),
          ),
          SizedBox(height: AppDimens.lg),
          AppChoiceCard(
            key: const Key('welcome_join'),
            icon: AdaptiveIcons.scanQr(context),
            title: l10n.welcomeJoinTitle,
            detail: l10n.welcomeJoinBody,
            perks: [l10n.welcomeJoinPerkPlan, l10n.welcomeJoinPerkMedia],
            highlighted: true,
            onTap: onJoin,
          ),
          SizedBox(height: AppDimens.sm2),
          AppChoiceCard(
            key: const Key('welcome_solo'),
            icon: AdaptiveIcons.person(context),
            title: l10n.welcomeSoloTitle,
            detail: l10n.welcomeSoloBody,
            perks: [l10n.welcomeSoloPerkPhone, l10n.welcomeSoloPerkPlan],
            onTap: onSolo,
          ),
          SizedBox(height: AppDimens.sm),
          ...footer,
          SizedBox(height: AppDimens.sm),
        ],
      ),
    );
  }
}
