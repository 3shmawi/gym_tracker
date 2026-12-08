import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/legal/legal_links_row.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The first screen: three short intro slides (with Skip), then "How do you
/// want to start?" (design board 1, last phone): join a gym or train
/// alone. A language switch is in the top bar on every step.
///
/// The choice is two cards of equal weight (join is the green-outlined one)
/// and a link for people who already have a code. Pure UI.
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
    super.key,
  });

  final VoidCallback onJoin;
  final VoidCallback onSolo;
  final VoidCallback onHaveCode;

  /// The other language was picked in the top bar.
  final ValueChanged<Locale> onLocaleChanged;

  /// "I already have an account": sign in by email code and bring the
  /// training back (behind the `training_backup` flag; hidden while null).
  final VoidCallback? onHaveAccount;

  /// Shown under "By continuing you agree to…": choosing how to start is
  /// agreeing (YouTube API Services Developer Policies III.A).
  final List<LegalLink> legalLinks;

  /// The three intro slides before the choice. Off: only the choice.
  final bool showIntro;

  /// Skip was tapped on this slide (0..2).
  final ValueChanged<int>? onIntroSkipped;

  /// The page to open on (0..3). For tests and screenshots.
  @visibleForTesting
  final int initialPage;

  @override
  State<WelcomeView> createState() => _WelcomeViewState();
}

class _WelcomeViewState extends State<WelcomeView> {
  static const _slides = 3;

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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isArabic = Localizations.localeOf(context).languageCode == 'ar';
    final primary = Theme.of(context).colorScheme.primary;
    final brightness = Theme.of(context).brightness;
    final pages = <Widget>[
      if (widget.showIntro) ...[
        _IntroSlide(
          visual: ExcludeSemantics(
            child: AzmLogoAnimation(
              size: AppDimens.scaled(166),
              brightness: brightness,
              semanticsLabel: '',
            ),
          ),
          title: l10n.introWelcomeTitle,
          body: l10n.introWelcomeBody,
        ),
        _IntroSlide(
          visual: AppOrb(icon: AdaptiveIcons.nextWorkout(context)),
          title: l10n.introNextTitle,
          body: l10n.introNextBody,
        ),
        _IntroSlide(
          visual: AppOrb(icon: AdaptiveIcons.progress(context)),
          title: l10n.introLastTitle,
          body: l10n.introLastBody,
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
      leading: const SizedBox.shrink(),
      padBottom: false,
      actions: [
        Tooltip(
          message: l10n.welcomeLanguageHint,
          child: TextButton.icon(
            key: const Key('welcome_language'),
            onPressed: () =>
                widget.onLocaleChanged(Locale(isArabic ? 'en' : 'ar')),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, AppDimens.minTouchTarget),
              foregroundColor: primary,
            ),
            icon: Icon(AdaptiveIcons.language(context)),
            label: Text(
              isArabic ? l10n.languageEnglish : l10n.languageArabic,
              style: AppTextStyles.label.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ),
        if (_onIntro)
          TextButton(
            key: const Key('welcome_skip'),
            onPressed: () {
              widget.onIntroSkipped?.call(_index);
              _goTo(_slides);
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(0, AppDimens.minTouchTarget),
              foregroundColor: primary,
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
          _dock(context),
        ],
      ),
    );
  }

  /// Under the two cards, in the same scrolling list (never under the dock,
  /// where it hid the second card on small phones and with large text).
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
              foregroundColor: Theme.of(context).colorScheme.primary,
            ),
            child: Text(
              l10n.backupHaveAccount,
              style: AppTextStyles.label.copyWith(
                fontSize: AppDimens.scaled(15),
                fontWeight: FontWeight.w700,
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
            if (widget.showIntro) ...[
              AppSegmentedProgress(
                total: _slides + 1,
                current: (_index + 1).toDouble(),
                semanticLabel: l10n.introStep(_index + 1, _slides + 1),
              ),
              SizedBox(height: AppDimens.sm2),
            ],
            if (_onIntro)
              AppPrimaryButton(
                key: const Key('welcome_next'),
                label: _index == _slides - 1
                    ? l10n.introGetStarted
                    : l10n.introNext,
                onPressed: () => _goTo(_index + 1),
              ),
          ],
        ),
      ),
    );
  }
}

/// One intro slide: a picture, a title and a line. Scrolls (never
/// overflows) with large text on a small phone.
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
                visual,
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

/// The last page: join a gym or train alone.
class _ChoicePage extends StatelessWidget {
  const new({
    required this.onJoin,
    required this.onSolo,
    required this.brightness,
    required this.footer,
  });

  final VoidCallback onJoin;
  final List<Widget> footer;
  final VoidCallback onSolo;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return ListView(
      padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
      children: [
        Center(
          child: ExcludeSemantics(
            child: AzmLogoAnimation(
              size: AppDimens.scaled(96),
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
          highlighted: true,
          onTap: onJoin,
        ),
        SizedBox(height: AppDimens.sm2),
        AppChoiceCard(
          key: const Key('welcome_solo'),
          icon: AdaptiveIcons.person(context),
          title: l10n.welcomeSoloTitle,
          detail: l10n.welcomeSoloBody,
          onTap: onSolo,
        ),
        SizedBox(height: AppDimens.sm),
        ...footer,
        SizedBox(height: AppDimens.sm),
      ],
    );
  }
}
