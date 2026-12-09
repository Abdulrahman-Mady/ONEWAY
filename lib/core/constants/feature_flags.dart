/// Build-time switches for features that are kept in the code but hidden.
abstract final class FeatureFlags {
  /// Government information: the "دليلك في مصر" rights & services guide,
  /// official hotlines and emergency numbers, and the voice assistant's answers
  /// about them.
  ///
  /// Off since 1.0.5: Google Play rejected 1.0.3/1.0.4 under the Misleading
  /// Claims policy (government information must link to official sources).
  /// Before turning it back on, every number and fact must link to an official
  /// source that shows it (see lib/features/guide/official_sources.dart).
  static const bool governmentInfo = false;
}
