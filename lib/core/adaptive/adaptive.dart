import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Platform-adaptive building blocks: Cupertino look on iOS/macOS,
/// Material on Android. Prefer Flutter's own `.adaptive` constructors
/// (`Switch.adaptive`, `AlertDialog.adaptive`,
/// `CircularProgressIndicator.adaptive`, `showAdaptiveDialog`) and these
/// widgets over platform checks inside feature code.
extension AdaptivePlatform on BuildContext {
  bool get isCupertino {
    final platform = Theme.of(this).platform;
    return platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
  }
}

/// Primary call-to-action button.
class AdaptiveButton extends StatelessWidget {
  const new({required this.onPressed, required this.child, super.key});

  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.isCupertino) {
      return CupertinoButton.filled(onPressed: onPressed, child: child);
    }
    return FilledButton(onPressed: onPressed, child: child);
  }
}

/// An action button for `AlertDialog.adaptive`.
class AdaptiveDialogAction extends StatelessWidget {
  const new({
    required this.onPressed,
    required this.child,
    this.isDefault = false,
    this.isDestructive = false,
    super.key,
  });

  final VoidCallback onPressed;
  final Widget child;
  final bool isDefault;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    if (context.isCupertino) {
      return CupertinoDialogAction(
        onPressed: onPressed,
        isDefaultAction: isDefault,
        isDestructiveAction: isDestructive,
        child: child,
      );
    }
    final color = isDestructive ? Theme.of(context).colorScheme.error : null;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(foregroundColor: color),
      child: child,
    );
  }
}

/// Picks a day: the Cupertino wheel in a bottom sheet on iOS, the Material
/// calendar on Android. Days after [last] and before [first] can't be
/// chosen. Returns null when dismissed.
Future<DateTime?> showAdaptiveDatePicker({
  required BuildContext context,
  required DateTime initial,
  required DateTime first,
  required DateTime last,
  required String doneLabel,
}) {
  if (!context.isCupertino) {
    return showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
  }
  var picked = initial;
  return showCupertinoModalPopup<DateTime>(
    context: context,
    builder: (sheet) => ColoredBox(
      color: CupertinoColors.systemBackground.resolveFrom(sheet),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 216,
              child: CupertinoDatePicker(
                mode: CupertinoDatePickerMode.date,
                initialDateTime: initial,
                minimumDate: first,
                maximumDate: last,
                onDateTimeChanged: (value) => picked = value,
              ),
            ),
            CupertinoButton(
              onPressed: () => Navigator.of(sheet).pop(picked),
              child: Text(doneLabel),
            ),
          ],
        ),
      ),
    ),
  );
}

/// One choice of [showAdaptiveActionSheet].
class AdaptiveAction<T> {
  const new({required this.label, required this.value, this.icon});

  final String label;
  final T value;
  final IconData? icon;
}

/// A short list of choices: the Cupertino action sheet on iOS, a Material
/// bottom sheet on Android. Returns the chosen value, null when dismissed.
Future<T?> showAdaptiveActionSheet<T>({
  required BuildContext context,
  required String title,
  required List<AdaptiveAction<T>> actions,
  required String cancelLabel,
}) {
  if (context.isCupertino) {
    return showCupertinoModalPopup<T>(
      context: context,
      builder: (sheet) => CupertinoActionSheet(
        title: Text(title),
        actions: [
          for (final a in actions)
            CupertinoActionSheetAction(
              onPressed: () => Navigator.of(sheet).pop(a.value),
              child: Text(a.label),
            ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(sheet).pop(),
          child: Text(cancelLabel),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final a in actions)
            ListTile(
              leading: a.icon == null ? null : Icon(a.icon),
              title: Text(a.label),
              onTap: () => Navigator.of(sheet).pop(a.value),
            ),
        ],
      ),
    ),
  );
}

/// Adaptive icons for the few icons that differ between platforms.
abstract final class AdaptiveIcons {
  static IconData settings(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.settings : Icons.settings_outlined;

  /// The in-app guide (help) button and row.
  static IconData help(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.question_circle : Icons.help_outline;

  static IconData check(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.check_mark : Icons.check;

  static IconData back(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.back : Icons.arrow_back;

  /// Notes (the home button, the workout's note button).
  static IconData note(BuildContext context) => context.isCupertino
      ? CupertinoIcons.square_pencil
      : Icons.sticky_note_2_outlined;

  /// Link a note to an exercise.
  static IconData link(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.link : Icons.link;

  /// Send a note. The arrow mirrors itself in RTL (it points to the end).
  static IconData send(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.arrow_up_circle_fill : Icons.send;

  static IconData thumbUp(BuildContext context) => context.isCupertino
      ? CupertinoIcons.hand_thumbsup
      : Icons.thumb_up_outlined;

  static IconData thumbDown(BuildContext context) => context.isCupertino
      ? CupertinoIcons.hand_thumbsdown
      : Icons.thumb_down_outlined;

  static IconData copy(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.doc_on_doc : Icons.copy_outlined;

  static IconData edit(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.pencil : Icons.edit_outlined;

  static IconData delete(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.delete : Icons.delete_outline;

  /// Legal pages: a privacy policy, terms, a video service's terms and a
  /// site on the web (the consent sheet).
  static IconData privacy(BuildContext context) => context.isCupertino
      ? CupertinoIcons.lock_shield
      : Icons.privacy_tip_outlined;

  static IconData terms(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.doc_text : Icons.gavel_outlined;

  static IconData video(BuildContext context) => context.isCupertino
      ? CupertinoIcons.play_rectangle
      : Icons.smart_display_outlined;

  static IconData web(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.globe : Icons.public;

  static IconData close(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.xmark : Icons.close;

  /// The language switch (first screens).
  static IconData language(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.globe : Icons.language;

  /// The "next workout" picture of the intro.
  static IconData nextWorkout(BuildContext context) => context.isCupertino
      ? CupertinoIcons.calendar_today
      : Icons.event_available_outlined;

  /// The "progress" picture of the intro.
  static IconData progress(BuildContext context) => context.isCupertino
      ? CupertinoIcons.chart_bar_alt_fill
      : Icons.trending_up;

  /// Scan a gym's QR code.
  static IconData scanQr(BuildContext context) => context.isCupertino
      ? CupertinoIcons.qrcode_viewfinder
      : Icons.qr_code_scanner;

  /// Train on my own.
  static IconData person(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.person : Icons.person_outline;

  /// A forward chevron that points the reading way: right in English, left
  /// in Arabic. `CupertinoIcons.chevron_forward` doesn't set
  /// `matchTextDirection`, so on iOS it pointed right in Arabic too (owner
  /// report 2026-12-20, the Body card on Progress); this copy does.
  static IconData forward(BuildContext context) =>
      context.isCupertino ? _cupertinoForward : Icons.chevron_right;

  static const _cupertinoForward = IconData(
    0xf3d1, // CupertinoIcons.chevron_forward
    fontFamily: CupertinoIcons.iconFont,
    fontPackage: CupertinoIcons.iconFontPackage,
    matchTextDirection: true,
  );

  /// A rise (the weight went up).
  static IconData trendUp(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.arrow_up : Icons.arrow_upward;

  /// The member's gym card (docs/designs/gym_desk.md §6.14).
  static IconData gymCard(BuildContext context) => context.isCupertino
      ? CupertinoIcons.creditcard
      : Icons.credit_card_outlined;

  /// News from the gym (docs/designs/gym_announcements.md).
  static IconData megaphone(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.speaker_2 : Icons.campaign_outlined;

  /// A coach's space (a coach is a workspace like a gym).
  static IconData coach(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.sportscourt : Icons.sports_outlined;

  /// Notifications (the gym news on the phone).
  static IconData bell(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.bell : Icons.notifications_outlined;

  /// Check in at the gym.
  static IconData checkIn(BuildContext context) => context.isCupertino
      ? CupertinoIcons.checkmark_seal
      : Icons.how_to_reg_outlined;

  /// End the link between a gym card and the account.
  static IconData unlink(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.minus_circle : Icons.link_off;

  /// No internet.
  static IconData offline(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.wifi_slash : Icons.wifi_off;

  /// A subscription that needs the front desk (ended, frozen).
  static IconData needsDesk(BuildContext context) => context.isCupertino
      ? CupertinoIcons.exclamationmark_circle
      : Icons.error_outline;

  /// A check-in that did not happen because of the code scanned.
  static IconData wrongCode(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.qrcode : Icons.qr_code_2;

  /// Renew a subscription by transfer.
  static IconData renew(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.arrow_2_circlepath : Icons.autorenew;

  /// Freeze a subscription.
  static IconData freeze(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.snow : Icons.ac_unit;

  /// The member's list of requests to the gym.
  static IconData requests(BuildContext context) => context.isCupertino
      ? CupertinoIcons.list_bullet
      : Icons.receipt_long_outlined;

  /// Open a link in the browser.
  static IconData openLink(BuildContext context) => context.isCupertino
      ? CupertinoIcons.arrow_up_right_square
      : Icons.open_in_new;

  /// A request that went through.
  static IconData sent(BuildContext context) => context.isCupertino
      ? CupertinoIcons.checkmark_circle
      : Icons.check_circle_outline;

  /// Body measurements (the Body card and screen).
  static IconData body(BuildContext context) => context.isCupertino
      ? CupertinoIcons.person_crop_circle
      : Icons.accessibility_new_outlined;

  /// Weight (the scale).
  static IconData scale(BuildContext context) => context.isCupertino
      ? CupertinoIcons.gauge
      : Icons.monitor_weight_outlined;

  /// Open a block of fields ("More measurements").
  static IconData expand(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.chevron_down : Icons.expand_more;

  /// Close an open block of fields.
  static IconData collapse(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.chevron_up : Icons.expand_less;

  /// Pick a date.
  static IconData calendar(BuildContext context) => context.isCupertino
      ? CupertinoIcons.calendar
      : Icons.calendar_today_outlined;

  /// Add (a measurement).
  static IconData add(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.add : Icons.add;

  /// Progress photos (SF `photo`).
  static IconData photo(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.photo : Icons.photo_outlined;

  /// Take a photo (SF `camera`).
  static IconData camera(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.camera : Icons.photo_camera_outlined;

  /// Nutrition (fork and knife; SF has none among the bundled icons).
  static IconData nutrition(BuildContext context) => Icons.restaurant_outlined;

  /// Water (SF `drop`).
  static IconData water(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.drop : Icons.water_drop_outlined;

  /// Take away (SF `minus`).
  static IconData minus(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.minus : Icons.remove;

  /// A screen's options (SF `ellipsis`).
  static IconData more(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.ellipsis : Icons.more_horiz;

  /// Messages with a coach (SF `bubble.left`).
  static IconData chat(BuildContext context) => context.isCupertino
      ? CupertinoIcons.chat_bubble_2
      : Icons.chat_bubble_outline;

  /// Report a message (SF `flag`).
  static IconData report(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.flag : Icons.flag_outlined;

  /// A message waiting to be sent (SF `clock`).
  static IconData clock(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.clock : Icons.schedule;

  /// "Your plan" (a list of exercises).
  static IconData planList(BuildContext context) => context.isCupertino
      ? CupertinoIcons.list_bullet
      : Icons.format_list_bulleted;

  /// The theme row (light / dark).
  static IconData theme(BuildContext context) => context.isCupertino
      ? CupertinoIcons.circle_lefthalf_fill
      : Icons.contrast;

  /// "My account".
  static IconData account(BuildContext context) => context.isCupertino
      ? CupertinoIcons.person_crop_circle
      : Icons.account_circle_outlined;

  /// Open-source licenses.
  static IconData licenses(BuildContext context) => context.isCupertino
      ? CupertinoIcons.doc_plaintext
      : Icons.description_outlined;

  /// The pose check for testers.
  static IconData moveCheck(BuildContext context) => context.isCupertino
      ? CupertinoIcons.person_crop_square
      : Icons.accessibility_new_rounded;

  /// Switch between gyms.
  static IconData swap(BuildContext context) => context.isCupertino
      ? CupertinoIcons.arrow_right_arrow_left
      : Icons.swap_horiz;

  /// Upload a solo log to the gym.
  static IconData cloudUpload(BuildContext context) => context.isCupertino
      ? CupertinoIcons.cloud_upload
      : Icons.cloud_upload_outlined;

  /// Sign out / leave.
  static IconData logout(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.square_arrow_right : Icons.logout;

  /// Info (the version row).
  static IconData info(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.info : Icons.info_outline;

  /// An e-mail.
  static IconData mail(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.mail : Icons.mail_outline;

  /// Share (the coach card's "share my solo workouts").
  static IconData share(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.share : Icons.ios_share;

  /// The menu button.
  static IconData menu(BuildContext context) =>
      context.isCupertino ? CupertinoIcons.line_horizontal_3 : Icons.menu;

  /// Training stats (the progress row of the menu).
  static IconData chart(BuildContext context) => context.isCupertino
      ? CupertinoIcons.chart_bar_alt_fill
      : Icons.show_chart;

  /// Move games.
  static IconData move(BuildContext context) => context.isCupertino
      ? CupertinoIcons.sportscourt
      : Icons.sports_gymnastics;
}
