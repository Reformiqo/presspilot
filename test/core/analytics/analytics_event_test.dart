import 'package:flutter_test/flutter_test.dart';
import 'package:presspilot/core/analytics/analytics_event.dart';
import 'package:presspilot/core/analytics/failure_reason.dart';
import 'package:presspilot/core/errors/failure.dart';
import 'package:presspilot/features/lead/application/lead_wizard_controller.dart';
import 'package:presspilot/features/lead/application/lead_wizard_state.dart';

void main() {
  group('AnalyticsEvent', () {
    test('names satisfy the GA4 constraints', () {
      final events = <AnalyticsEvent>[
        AnalyticsEvent.appLaunched,
        AnalyticsEvent.activated,
        AnalyticsEvent.onboardingStep(1),
        AnalyticsEvent.onboardingDone(skipped: true),
        AnalyticsEvent.leadWizardStep(
          step: LeadWizardStepId.phone,
          action: LeadStepAction.skipped,
        ),
        AnalyticsEvent.leadCaptured(intent: AuthIntent.signup),
        AnalyticsEvent.authStage(AuthStage.exchangingToken),
        AnalyticsEvent.authOutcome(
          method: AuthMethod.twoFactor,
          success: false,
          reason: AuthFailureReason.invalidTwoFactorCode,
        ),
        AnalyticsEvent.signupStage(SignupStage.otpRejected),
        AnalyticsEvent.signupOutcome(success: true),
        AnalyticsEvent.tokenExchange(
          outcome: TokenExchangeOutcome.noSession,
          sessionIdPresent: false,
        ),
        AnalyticsEvent.featureUsed(AppFeature.webhookPush),
        AnalyticsEvent.siteTabViewed(SiteTab.backups),
        AnalyticsEvent.serverTabViewed(ServerTab.plays),
        AnalyticsEvent.resourceAction(
          kind: ResourceKind.site,
          action: ResourceAction.deploy,
          success: true,
        ),
        AnalyticsEvent.inventorySized(kind: ResourceKind.site, count: 7),
        AnalyticsEvent.searchRun(resultCount: 0),
        AnalyticsEvent.offlineSnapshotServed(ResourceKind.bench),
        AnalyticsEvent.settingToggled(
          setting: TrackedSetting.analytics,
          enabled: false,
        ),
        AnalyticsEvent.notificationPrompt(
          choice: NotificationPromptChoice.dismissed,
        ),
        AnalyticsEvent.partnerPrompt(
          choice: PartnerPromptChoice.accepted,
          source: PartnerPromptSource.postSignup,
        ),
        AnalyticsEvent.partnerLink(success: false),
      ];

      for (final event in events) {
        expect(
          event.name,
          matches(RegExp(r'^[a-z][a-z0-9_]{0,39}$')),
          reason: '${event.name} is not a legal GA4 event name',
        );
        expect(
          event.name,
          isNot(
            anyOf(
              startsWith('firebase_'),
              startsWith('google_'),
              startsWith('ga_'),
            ),
          ),
          reason: '${event.name} uses a reserved GA4 prefix',
        );
        expect(
          event.params.length,
          lessThanOrEqualTo(25),
          reason: '${event.name} exceeds the GA4 parameter limit',
        );
        for (final entry in event.params.entries) {
          expect(entry.key, matches(RegExp(r'^[a-z][a-z0-9_]{0,39}$')));
          // The structural guarantee: every value is an enum name or a
          // number. A caller cannot smuggle a site name, domain or email
          // through, because no factory accepts free-form text.
          expect(
            entry.value,
            anyOf(isA<int>(), isA<String>()),
            reason: '${event.name}.${entry.key} has an unexpected type',
          );
          if (entry.value is String) {
            final value = entry.value as String;
            expect(value.length, lessThanOrEqualTo(100));
            expect(
              value,
              matches(RegExp(r'^[A-Za-z][A-Za-z0-9_]*$')),
              reason:
                  '${event.name}.${entry.key} = "$value" is not an enum name',
            );
          }
        }
      }
    });

    test('failure reasons never carry the server message', () {
      const failure = ValidationFailure(
        message: 'Site acme.frappe.cloud already exists',
        detail: 'HTTP 417 · DuplicateEntryError',
      );
      final event = AnalyticsEvent.authOutcome(
        method: AuthMethod.password,
        success: false,
        reason: analyticsReasonFor(failure),
      );
      expect(event.params['reason'], 'validation');
      expect(event.params.values.join(' '), isNot(contains('acme')));
    });
  });

  group('analyticsReasonFor', () {
    test('maps every failure type to a coarse bucket', () {
      expect(
        analyticsReasonFor(const NetworkFailure()),
        AuthFailureReason.network,
      );
      expect(
        analyticsReasonFor(
          const AuthFailure(
            message: '',
            kind: AuthFailureKind.invalidCredentials,
          ),
        ),
        AuthFailureReason.invalidCredentials,
      );
      expect(
        analyticsReasonFor(
          const AuthFailure(
            message: '',
            kind: AuthFailureKind.invalidTwoFactorCode,
          ),
        ),
        AuthFailureReason.invalidTwoFactorCode,
      );
      expect(
        analyticsReasonFor(
          const AuthFailure(message: '', kind: AuthFailureKind.sessionInvalid),
        ),
        AuthFailureReason.sessionInvalid,
      );
      expect(
        analyticsReasonFor(const AuthFailure(message: '')),
        AuthFailureReason.unknown,
      );
      expect(
        analyticsReasonFor(const PermissionFailure()),
        AuthFailureReason.permission,
      );
      expect(
        analyticsReasonFor(const TokenExchangeFailure(message: '')),
        AuthFailureReason.tokenExchange,
      );
      expect(
        analyticsReasonFor(const ValidationFailure(message: '')),
        AuthFailureReason.validation,
      );
      expect(
        analyticsReasonFor(const RateLimitFailure()),
        AuthFailureReason.rateLimited,
      );
      expect(
        analyticsReasonFor(const ServerFailure()),
        AuthFailureReason.serverError,
      );
      expect(
        analyticsReasonFor(const UnknownFailure()),
        AuthFailureReason.unknown,
      );
    });
  });

  group('CountBucket', () {
    test('buckets counts instead of reporting them exactly', () {
      expect(CountBucket.of(0), CountBucket.zero);
      expect(CountBucket.of(-3), CountBucket.zero);
      expect(CountBucket.of(1), CountBucket.one);
      expect(CountBucket.of(5), CountBucket.few);
      expect(CountBucket.of(6), CountBucket.dozens);
      expect(CountBucket.of(20), CountBucket.dozens);
      expect(CountBucket.of(21), CountBucket.hundreds);
      expect(CountBucket.of(100), CountBucket.hundreds);
      expect(CountBucket.of(101), CountBucket.many);
    });
  });

  group('taxonomy sync', () {
    test('LeadWizardStepId mirrors LeadWizardStep name-for-name', () {
      expect(
        LeadWizardStepId.values.map((step) => step.name).toList(),
        LeadWizardStep.values.map((step) => step.name).toList(),
      );
      // analyticsStepId does a byName lookup, so a rename on either side must
      // fail here rather than at runtime in front of a user.
      for (final step in LeadWizardStep.values) {
        expect(analyticsStepId(step).name, step.name);
      }
    });
  });
}
