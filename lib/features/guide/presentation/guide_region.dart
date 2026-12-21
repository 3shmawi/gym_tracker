import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where the AI guide is not offered: the EEA (EU 27 + Iceland,
/// Liechtenstein, Norway), Switzerland and the UK. Gemini's unpaid services
/// may not be offered there (docs/designs/in_app_guide.md §7.2).
const Set<String> guideBlockedCountries = {
  // EU
  'AT', 'BE', 'BG', 'HR', 'CY', 'CZ', 'DK', 'EE', 'FI', 'FR', 'DE', 'GR',
  'HU', 'IE', 'IT', 'LV', 'LT', 'LU', 'MT', 'NL', 'PL', 'PT', 'RO', 'SK',
  'SI', 'ES', 'SE',
  // EEA, Switzerland, UK
  'IS', 'LI', 'NO', 'CH', 'GB',
};

/// Whether [countryCode] (ISO 3166-1 alpha-2) is a blocked region. Unknown
/// is not blocked: the server's 451 is the real gate.
bool guideRegionBlocked(String? countryCode) =>
    countryCode != null &&
    guideBlockedCountries.contains(countryCode.toUpperCase());

/// The device's country from its locale. Override in tests.
final deviceCountryProvider = Provider<String?>(
  (ref) => PlatformDispatcher.instance.locale.countryCode,
);
