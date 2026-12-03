import 'package:bear_trail/core/emergency_alerts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 3, 10);
  EmergencyAlert alert({
    int revision = 0,
    bool cancelled = false,
    bool verified = true,
    DateTime? expiresAt,
    String host = 'example.invalid',
  }) => EmergencyAlert(
    id: 'alert-1',
    source: Uri.https(host, '/alerts/1'),
    originalText: 'Synthetic test warning',
    publishedAt: now.subtract(const Duration(hours: 1)),
    retrievedAt: now,
    expiresAt: expiresAt,
    regionIds: {'naryn'},
    verified: verified,
    cancelled: cancelled,
    revision: revision,
  );

  test('unknown expiry is not assumed expired', () {
    expect(alert().lifecycleAt(now), AlertLifecycle.expiryUnknown);
  });

  test('expiry boundary and cancellation', () {
    expect(alert(expiresAt: now).lifecycleAt(now), AlertLifecycle.expired);
    expect(alert(expiresAt: now.add(const Duration(seconds: 1)))
        .lifecycleAt(now), AlertLifecycle.active);
    expect(alert(cancelled: true).lifecycleAt(now), AlertLifecycle.cancelled);
  });

  test('only verified named regions match', () {
    expect(alert().matchesRegion('naryn'), isTrue);
    expect(alert().matchesRegion(''), isFalse);
    expect(alert().matchesRegion('osh'), isFalse);
    expect(alert(verified: false).matchesRegion('naryn'), isFalse);
  });

  test('feed outage and missing fetch are unavailable', () {
    expect(alertFeedStatus(now: now, lastSuccessfulFetch: now,
        sourceAvailable: false), AlertFeedStatus.unavailable);
    expect(alertFeedStatus(now: now, lastSuccessfulFetch: null,
        sourceAvailable: true), AlertFeedStatus.unavailable);
  });

  test('freshness threshold and future clock are conservative', () {
    AlertFeedStatus status(DateTime fetched) => alertFeedStatus(
      now: now, lastSuccessfulFetch: fetched, sourceAvailable: true);
    expect(status(now), AlertFeedStatus.current);
    expect(status(now.subtract(const Duration(hours: 3))), AlertFeedStatus.stale);
    expect(status(now.add(const Duration(seconds: 1))), AlertFeedStatus.stale);
  });

  test('newer revision wins regardless of order', () {
    final newer = alert(revision: 2);
    final older = alert(revision: 1);
    expect(latestEmergencyAlerts([newer, older]).single, same(newer));
    expect(latestEmergencyAlerts([older, newer]).single, same(newer));
  });

  test('cancellation wins ties and duplicates collapse', () {
    final original = alert();
    final cancelled = alert(cancelled: true);
    expect(latestEmergencyAlerts([original, original, cancelled]).single,
        same(cancelled));
    expect(latestEmergencyAlerts([cancelled, original]).single, same(cancelled));
  });

  test('malformed sources cannot crash alert deduplication', () {
    EmergencyAlert invalid(String source, String id) => EmergencyAlert(
      id: id, source: Uri.parse(source), originalText: 'Synthetic',
      publishedAt: now, retrievedAt: now);
    expect(latestEmergencyAlerts([
      invalid('/relative', 'a'),
      invalid('file:///tmp/test', 'b'),
      invalid('http://example.invalid/a', 'c'),
      invalid('https://user@example.invalid/a', 'd'),
      invalid('https://example.invalid/a', ' '),
      alert(),
    ]), hasLength(1));
  });

  test('different source origins keep independent records', () {
    expect(latestEmergencyAlerts([alert(), alert(host: 'other.invalid')]),
        hasLength(2));
  });
}
