import 'package:app_settings/app_settings.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/gym/presentation/scanner_camera.dart';
import 'package:gym_tracker/features/gym/presentation/scanner_view.dart';

/// The camera behind the gym card's two scans (a link code, the gym's
/// check-in QR): [ScannerView] with its own words, one result per scan. The
/// parent says when a scanned text is being used ([busy]) and what to do
/// with it ([onScanned]); frames that come meanwhile are ignored. The camera
/// is asked for only when this widget is built; nothing is recorded or kept
/// (`scannerCameraBuilderProvider`).
class CardScanner extends ConsumerStatefulWidget {
  const new({
    required this.title,
    required this.hint,
    required this.busyLabel,
    required this.onScanned,
    required this.onClose,
    this.busy = false,
    this.typeLabel,
    this.onType,
    super.key,
  });

  final String title;
  final String hint;
  final String busyLabel;
  final ValueChanged<String?> onScanned;
  final VoidCallback onClose;

  /// A scan is being used: the screen says so and frames are ignored.
  final bool busy;

  /// The other way in, offered in the viewfinder and on every dead end.
  final String? typeLabel;
  final VoidCallback? onType;

  @override
  ConsumerState<CardScanner> createState() => _CardScannerState();
}

class _CardScannerState extends ConsumerState<CardScanner> {
  ScannerMode _problem = ScannerMode.live;
  var _retry = 0;

  @override
  Widget build(BuildContext context) {
    final cameraBuilder = ref.watch(scannerCameraBuilderProvider);
    final mode = widget.busy ? ScannerMode.joining : _problem;
    return ScannerView(
      mode: mode,
      title: widget.title,
      hint: widget.hint,
      busyLabel: widget.busyLabel,
      typeLabel: widget.typeLabel,
      onClose: widget.onClose,
      onTypeCode: widget.onType,
      camera: mode == ScannerMode.live
          ? KeyedSubtree(
              key: ValueKey(_retry),
              child: cameraBuilder(
                context,
                onScanned: (raw) {
                  if (!widget.busy) widget.onScanned(raw);
                },
                onProblem: (problem) {
                  if (!mounted) return;
                  setState(
                    () => _problem = problem == CameraProblem.denied
                        ? ScannerMode.denied
                        : ScannerMode.unavailable,
                  );
                },
              ),
            )
          : null,
      onOpenSettings: AppSettings.openAppSettings,
      onRetry: () => setState(() {
        _problem = ScannerMode.live;
        _retry++;
      }),
    );
  }
}
