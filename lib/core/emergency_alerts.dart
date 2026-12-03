enum AlertFeedStatus { unavailable, stale, current }
enum AlertLifecycle { active, expiryUnknown, expired, cancelled }

class EmergencyAlert {
  final String id;
  final Uri source;
  final String originalText;
  final DateTime publishedAt;
  final DateTime retrievedAt;
  final DateTime? expiresAt;
  final Set<String> regionIds;
  final bool verified;
  final bool cancelled;
  final int revision;

  EmergencyAlert({
    required this.id,
    required this.source,
    required this.originalText,
    required this.publishedAt,
    required this.retrievedAt,
    this.expiresAt,
    Set<String> regionIds = const {},
    this.verified = false,
    this.cancelled = false,
    this.revision = 0,
  }) : regionIds = Set.unmodifiable(regionIds);

  AlertLifecycle lifecycleAt(DateTime now) {
    if (cancelled) return AlertLifecycle.cancelled;
    final expiry = expiresAt;
    if (expiry == null) return AlertLifecycle.expiryUnknown;
    return now.isBefore(expiry)
        ? AlertLifecycle.active
        : AlertLifecycle.expired;
  }

  // A region match is not an exact route intersection.
  bool matchesRegion(String regionId) =>
      verified && regionId.isNotEmpty && regionIds.contains(regionId);
}

AlertFeedStatus alertFeedStatus({
  required DateTime now,
  required DateTime? lastSuccessfulFetch,
  required bool sourceAvailable,
  Duration maxAge = const Duration(hours: 3),
}) {
  if (!sourceAvailable || lastSuccessfulFetch == null) {
    return AlertFeedStatus.unavailable;
  }
  final age = now.difference(lastSuccessfulFetch);
  if (age.isNegative || age >= maxAge) return AlertFeedStatus.stale;
  return AlertFeedStatus.current;
}

// Even a current feed with no matching alerts does not establish route safety.
List<EmergencyAlert> latestEmergencyAlerts(Iterable<EmergencyAlert> records) {
  final latest = <String, EmergencyAlert>{};
  for (final record in records) {
    // Reject malformed/non-web sources before reading Uri.origin.
    if (record.source.scheme != 'https' || record.source.host.isEmpty ||
        record.source.userInfo.isNotEmpty || record.id.trim().isEmpty) {
      continue;
    }
    final key = '${record.source.origin}|${record.id}';
    final old = latest[key];
    if (old == null || record.revision > old.revision ||
        (record.revision == old.revision && record.cancelled && !old.cancelled)) {
      latest[key] = record;
    }
  }
  return List.unmodifiable(latest.values);
}
