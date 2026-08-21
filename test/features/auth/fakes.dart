import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/core/storage/connection_profile.dart';
import 'package:presspilot/core/storage/credential_store.dart';
import 'package:presspilot/features/auth/domain/auth_models.dart';
import 'package:presspilot/features/auth/domain/auth_repository.dart';

class InMemoryCredentialStore extends CredentialStore {
  ConnectionProfile? stored;

  @override
  Future<List<ConnectionProfile>> readProfiles() async {
    final profile = stored;
    return profile == null ? const [] : [profile];
  }

  @override
  Future<ConnectionProfile?> readActiveProfile() async => stored;

  @override
  Future<void> addOrActivateProfile(ConnectionProfile profile) async {
    stored = profile;
  }

  @override
  Future<void> updateActiveProfile(ConnectionProfile profile) async {
    stored = profile;
  }

  @override
  Future<ConnectionProfile?> removeActiveProfile() async {
    stored = null;
    return null;
  }

  @override
  Future<void> wipe() async {
    stored = null;
  }
}

class FakeServerValidator implements ServerValidator {
  FakeServerValidator({this.result, this.failure});

  String? result;
  Failure? failure;
  final calls = <String>[];

  @override
  Future<String> validate(String input) async {
    calls.add(input);
    final error = failure;
    if (error != null) {
      throw error;
    }
    return result ?? 'https://cloud.frappe.io';
  }
}

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({required this.serverUrl});

  @override
  final String serverUrl;

  bool twoFactorEnabled = false;
  Failure? loginFailure;
  Failure? verifyFailure;
  Failure? exchangeFailure;
  Failure? accountFailure;
  Failure? apiKeyFailure;

  /// null → simulate missing endpoint (cookie fallback path).
  ApiCredentials? exchangeResult = const ApiCredentials(
    apiKey: 'key123',
    apiSecret: 'secret456',
  );
  bool exchangeReturnsNull = false;
  String? storedSessionId = 'sid-cookie-1';
  AccountInfo account = const AccountInfo(
    userEmail: 'jane@example.com',
    defaultTeam: 'team-1',
    teams: [TeamInfo(name: 'team-1', title: 'Acme')],
  );

  final log = <String>[];
  String? lastLoginEmail;
  String? lastLoginPassword;
  String? lastOtpCode;

  @override
  Future<bool> is2faEnabled(String email) async {
    log.add('is2faEnabled');
    return twoFactorEnabled;
  }

  @override
  Future<void> verify2fa({required String email, required String code}) async {
    log.add('verify2fa');
    lastOtpCode = code;
    final error = verifyFailure;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<void> login({required String email, required String password}) async {
    log.add('login');
    lastLoginEmail = email;
    lastLoginPassword = password;
    final error = loginFailure;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<ApiCredentials?> exchangeToken() async {
    log.add('exchangeToken');
    final error = exchangeFailure;
    if (error != null) {
      throw error;
    }
    return exchangeReturnsNull ? null : exchangeResult;
  }

  /// Teams that are recorded on the header of each account load, so tests can
  /// assert what was (and was not) stamped as `X-Press-Team`.
  final teamHeaders = <String?>[];

  /// When set, [accountFailure] / [apiKeyFailure] stop firing once this team
  /// is supplied — the shape of a server whose own team lookup is broken but
  /// which honours an explicit team.
  String? recoversWithTeam;

  /// `window.default_team` scraped off the dashboard page; null → absent.
  String? defaultTeam;

  /// `window["valid_teams"]` scraped off the dashboard page.
  List<TeamInfo> validTeams = const [];

  /// Mirrors the server: press `_get()` returns `get_current_team()` verbatim
  /// as the payload's `team`, so a request carrying `X-Press-Team` gets that
  /// same team back as the account default. Without this the fake would let a
  /// caller "recover" onto a team the server never confirmed.
  AccountInfo _echo(String? team) => team == null
      ? account
      : AccountInfo(
          userEmail: account.userEmail,
          defaultTeam: team,
          teams: account.teams,
          partnerEmail: account.partnerEmail,
          firstName: account.firstName,
          lastName: account.lastName,
        );

  @override
  Future<AccountInfo> fetchAccount({
    ApiCredentials? credentials,
    String? team,
  }) async {
    log.add('fetchAccount');
    teamHeaders.add(team);
    final error = accountFailure;
    if (error != null && !(team != null && team == recoversWithTeam)) {
      throw error;
    }
    return _echo(team);
  }

  @override
  Future<TeamBootstrap> fetchTeamBootstrap() async {
    log.add('fetchTeamBootstrap');
    return TeamBootstrap(defaultTeam: defaultTeam, teams: validTeams);
  }

  @override
  Future<AccountInfo> validateApiKey(
    ApiCredentials credentials, {
    String? team,
  }) async {
    log.add('validateApiKey');
    teamHeaders.add(team);
    final error = apiKeyFailure;
    if (error != null && !(team != null && team == recoversWithTeam)) {
      throw error;
    }
    return _echo(team);
  }

  @override
  Future<String?> sessionId() async => storedSessionId;

  // ── Signup (API_MAP §23) ──

  Failure? signupFailure;
  Failure? otpFailure;
  Failure? resendFailure;
  Failure? setupFailure;
  String signupResult = 'AR-0001';
  String otpResult = 'request-key-1';
  SignupSettings settings = const SignupSettings(
    countries: ['India', 'United States'],
    suggestedCountry: 'India',
  );
  String? lastSignupEmail;
  String? lastOtp;
  String? lastSetupKey;
  String? lastSetupCountry;

  @override
  Future<String> signup(String email) async {
    log.add('signup');
    lastSignupEmail = email;
    final error = signupFailure;
    if (error != null) {
      throw error;
    }
    return signupResult;
  }

  @override
  Future<String> verifyOtp({
    required String accountRequest,
    required String otp,
  }) async {
    log.add('verifyOtp');
    lastOtp = otp;
    final error = otpFailure;
    if (error != null) {
      throw error;
    }
    return otpResult;
  }

  @override
  Future<void> resendOtp(String accountRequest) async {
    log.add('resendOtp');
    final error = resendFailure;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<SignupSettings> signupSettings({String? timezone}) async {
    log.add('signupSettings');
    return settings;
  }

  @override
  Future<void> setupAccount({
    required String key,
    required String firstName,
    String? lastName,
    required String password,
    required String country,
  }) async {
    log.add('setupAccount');
    lastSetupKey = key;
    lastSetupCountry = country;
    final error = setupFailure;
    if (error != null) {
      throw error;
    }
  }
}
