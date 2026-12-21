import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/connectivity.dart';

/// Whether the device has a network connection (true until known).
final deviceOnlineProvider = StreamProvider<bool>(
  (ref) => ConnectivityStatus.onlineChanges,
);
