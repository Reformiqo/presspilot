import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:presspilot/core/storage/connection_profile.dart';
import 'package:presspilot/core/storage/credential_store.dart';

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

ConnectionProfile _profile(String email, {String team = 'team-1'}) =>
    ConnectionProfile(
      serverUrl: 'https://cloud.frappe.io',
      apiKey: 'key-$email',
      apiSecret: 'secret',
      team: team,
      userEmail: email,
    );

void main() {
  late CredentialStore store;

  setUp(() {
    store = CredentialStore(_MemoryStorage());
  });

  test('addOrActivateProfile appends and activates', () async {
    await store.addOrActivateProfile(_profile('a@x.com'));
    await store.addOrActivateProfile(_profile('b@x.com'));
    expect((await store.readProfiles()).length, 2);
    expect((await store.readActiveProfile())?.userEmail, 'b@x.com');
  });

  test('same server+user is replaced, not duplicated', () async {
    await store.addOrActivateProfile(_profile('a@x.com'));
    await store.addOrActivateProfile(_profile('b@x.com'));
    await store.addOrActivateProfile(_profile('a@x.com', team: 'team-2'));
    final profiles = await store.readProfiles();
    expect(profiles.length, 2);
    expect((await store.readActiveProfile())?.team, 'team-2');
  });

  test('setActiveIndex switches; out-of-range is a no-op', () async {
    await store.addOrActivateProfile(_profile('a@x.com'));
    await store.addOrActivateProfile(_profile('b@x.com'));
    final switched = await store.setActiveIndex(0);
    expect(switched?.userEmail, 'a@x.com');
    expect((await store.readActiveProfile())?.userEmail, 'a@x.com');
    expect(await store.setActiveIndex(7), isNull);
  });

  test('removeActiveProfile falls back to the next account', () async {
    await store.addOrActivateProfile(_profile('a@x.com'));
    await store.addOrActivateProfile(_profile('b@x.com'));
    final next = await store.removeActiveProfile();
    expect(next?.userEmail, 'a@x.com');
    expect((await store.readProfiles()).length, 1);
  });

  test('removing the last profile wipes the store', () async {
    await store.addOrActivateProfile(_profile('a@x.com'));
    expect(await store.removeActiveProfile(), isNull);
    expect(await store.readProfiles(), isEmpty);
    expect(await store.readActiveProfile(), isNull);
  });

  test('updateActiveProfile only touches the active entry', () async {
    await store.addOrActivateProfile(_profile('a@x.com'));
    await store.addOrActivateProfile(_profile('b@x.com'));
    await store.updateActiveProfile(_profile('b@x.com', team: 'team-9'));
    final profiles = await store.readProfiles();
    expect(profiles[0].team, 'team-1');
    expect(profiles[1].team, 'team-9');
  });
}
