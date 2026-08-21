import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:presspilot/core/notifications/seen_event_store.dart';

class _MemoryStorage extends Mock implements FlutterSecureStorage {
  final map = <String, String>{};

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => map[key];

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      map.remove(key);
    } else {
      map[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    map.remove(key);
  }
}

void main() {
  const ttl = 6 * 60 * 60 * 1000;

  group('shouldEmit (pure)', () {
    test('never-seen key emits', () {
      expect(shouldEmit(null, 'site:a:Broken', 1000), isTrue);
      expect(shouldEmit(const {}, 'site:a:Broken', 1000), isTrue);
    });

    test('key seen within the TTL is suppressed', () {
      final seen = {'site:a:Broken': 1000};
      expect(shouldEmit(seen, 'site:a:Broken', 1000 + ttl - 1), isFalse);
    });

    test('key seen past the TTL emits again', () {
      final seen = {'site:a:Broken': 1000};
      expect(shouldEmit(seen, 'site:a:Broken', 1000 + ttl), isTrue);
    });
  });

  group('pruneSeen (pure)', () {
    test('drops expired keys, keeps fresh ones', () {
      const now = 10 * ttl;
      final pruned = pruneSeen({
        'old': now - ttl - 1,
        'fresh': now - 1,
      }, now);
      expect(pruned.containsKey('old'), isFalse);
      expect(pruned.containsKey('fresh'), isTrue);
    });
  });

  group('deployDedupeKey', () {
    test('extracts the build from a deploy route', () {
      expect(
        deployDedupeKey('/benches/group-1/deploy?build=build-99'),
        'deploybuild:build-99',
      );
    });

    test('returns null for non-deploy routes', () {
      expect(deployDedupeKey('/sites/demo.frappe.cloud'), isNull);
      expect(deployDedupeKey('/benches/group-1'), isNull);
    });
  });

  group('SeenEventStore.markIfNew', () {
    late _MemoryStorage storage;
    late SeenEventStore store;

    setUp(() {
      storage = _MemoryStorage();
      store = SeenEventStore(storage);
    });

    test('first sighting emits, immediate repeat is deduped', () async {
      final now = DateTime(2026, 7, 20, 12);
      expect(await store.markIfNew('p1', 'site:a:Broken', now: now), isTrue);
      expect(await store.markIfNew('p1', 'site:a:Broken', now: now), isFalse);
    });

    test('different keys and profiles are independent', () async {
      final now = DateTime(2026, 7, 20, 12);
      expect(await store.markIfNew('p1', 'site:a:Broken', now: now), isTrue);
      expect(await store.markIfNew('p1', 'site:b:Broken', now: now), isTrue);
      // Same key under a different profile still emits.
      expect(await store.markIfNew('p2', 'site:a:Broken', now: now), isTrue);
    });

    test('re-emits after the TTL elapses', () async {
      final now = DateTime(2026, 7, 20, 12);
      final later = now.add(const Duration(hours: 7));
      expect(await store.markIfNew('p1', 'site:a:Broken', now: now), isTrue);
      expect(await store.markIfNew('p1', 'site:a:Broken', now: now), isFalse);
      expect(await store.markIfNew('p1', 'site:a:Broken', now: later), isTrue);
    });
  });
}
