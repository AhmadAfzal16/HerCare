import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/theme/theme_ext.dart';
import '../../providers/language_provider.dart';
import '../../providers/risk_provider.dart';
import 'm4_report_panel.dart';
import 'prenatal_phq9_panel.dart';
import 'recovery_panel.dart';

class RiskInsightsScreen extends StatefulWidget {
  const RiskInsightsScreen({super.key});

  @override
  State<RiskInsightsScreen> createState() => _RiskInsightsScreenState();
}

class _RiskInsightsScreenState extends State<RiskInsightsScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) {
        if (mounted) context.read<RiskProvider>().initialize();
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      context.read<RiskProvider>().refreshPermissions();
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<RiskProvider>();
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    return Scaffold(
      backgroundColor: context.hcBg,
      appBar: AppBar(
        title: Text(isUrdu ? 'صحت و سکون کے لیے مدد' : 'Wellbeing support'),
        actions: [
          IconButton(
            tooltip: isUrdu ? 'تجاویز تازہ کریں' : 'Refresh suggestions',
            onPressed:
                provider.loading || provider.working || provider.savingDetails
                    ? null
                    : provider.refreshReports,
            icon: provider.working
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: provider.initialize,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (provider.loading) ...[
                        const LinearProgressIndicator(),
                        const SizedBox(height: 12),
                      ],
                      M4ReportPanel(
                        key: ValueKey(('m4', provider.accountId)),
                        provider: provider,
                        isUrdu: isUrdu,
                      ),
                      const SizedBox(height: 16),
                      Card(
                        child: ExpansionTile(
                          key: const PageStorageKey('support-phone-settings'),
                          leading: const Icon(Icons.privacy_tip_outlined),
                          title: Text(isUrdu
                              ? 'فون کے اشاروں کی ترتیبات'
                              : 'Phone signal settings'),
                          childrenPadding:
                              const EdgeInsets.fromLTRB(12, 0, 12, 12),
                          expandedCrossAxisAlignment:
                              CrossAxisAlignment.stretch,
                          children: [
                            _PrivacyCard(provider: provider, isUrdu: isUrdu),
                            if (provider.status?.consentTier3 == true &&
                                provider.permissions.isAndroid) ...[
                              const SizedBox(height: 10),
                              _PermissionCard(
                                icon: Icons.notifications_active_outlined,
                                title: isUrdu
                                    ? 'پیغام کے اشارے'
                                    : 'Message-signal access',
                                description: isUrdu
                                    ? 'صرف 100 حروف تک کے پیغام کا آلہ پر تجزیہ ہوتا ہے۔ اصل متن کبھی محفوظ یا اپ لوڈ نہیں ہوتا۔'
                                    : 'Up to 100 preview characters are analysed on-device. Raw notification text is never stored or uploaded.',
                                enabled:
                                    provider.permissions.notificationAccess,
                                onPressed: provider.openNotificationSettings,
                                isUrdu: isUrdu,
                              ),
                              const SizedBox(height: 12),
                              _PermissionCard(
                                icon: Icons.phone_android_rounded,
                                title: isUrdu
                                    ? 'ڈیجیٹل استعمال کی رسائی'
                                    : 'Device-usage access',
                                description: isUrdu
                                    ? 'صرف مجموعی اسکرین ٹائم، رات کا استعمال اور ایپ تبدیلیوں کی تعداد شیئر ہوتی ہے۔'
                                    : 'Only aggregate screen time, late-night use and app-switch counts are shared.',
                                enabled: provider.permissions.usageAccess,
                                onPressed: provider.openUsageSettings,
                                isUrdu: isUrdu,
                              ),
                            ],
                            if (!provider.permissions.isAndroid &&
                                provider.status?.consentTier3 == true) ...[
                              const SizedBox(height: 10),
                              _InfoBanner(
                                text: isUrdu
                                    ? 'آلے سے معلومات خودکار طور پر لینے کی سہولت صرف اینڈرائیڈ پر ہے۔ اسکریننگ اور موڈ کے اندراجات سے مدد کی تجاویز حاصل ہو سکتی ہیں۔'
                                    : 'Phone signals are available on Android. Screening and mood check-ins can still help tailor suggestions.',
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (provider.error != null) ...[
                        const SizedBox(height: 14),
                        _ErrorCard(message: provider.error!),
                      ],
                      const SizedBox(height: 16),
                      RecoveryPanel(
                        key: ValueKey(('recovery', provider.accountId)),
                        provider: provider,
                        isUrdu: isUrdu,
                        showSummary: false,
                      ),
                      PrenatalPhq9Panel(
                        key: ValueKey(('prenatal-phq9', provider.accountId)),
                        provider: provider,
                        isUrdu: isUrdu,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrivacyCard extends StatelessWidget {
  const _PrivacyCard({required this.provider, required this.isUrdu});
  final RiskProvider provider;
  final bool isUrdu;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: _decoration(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.privacy_tip_outlined,
                    color: AppColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    isUrdu ? 'نجی نگرانی' : 'Privacy-controlled monitoring',
                    style: AppTextStyles.titleSmall,
                  ),
                ),
                Switch(
                  value: provider.status?.consentTier3 ?? false,
                  onChanged: provider.loading ||
                          provider.working ||
                          provider.savingDetails
                      ? null
                      : provider.setConsent,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              isUrdu
                  ? 'آپ اسے کسی بھی وقت بند کر سکتی ہیں۔ بند کرنے سے آلہ پر پیغامات کا تجزیہ فوراً رک جاتا ہے۔'
                  : 'You can turn this off at any time. Disabling it immediately stops on-device message analysis.',
              style: AppTextStyles.bodySmall,
            ),
          ],
        ),
      );
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.enabled,
    required this.onPressed,
    required this.isUrdu,
  });
  final IconData icon;
  final String title;
  final String description;
  final bool enabled;
  final VoidCallback onPressed;
  final bool isUrdu;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: _decoration(context),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: enabled ? AppColors.success : AppColors.warning),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTextStyles.titleSmall),
                  const SizedBox(height: 5),
                  Text(description, style: AppTextStyles.bodySmall),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: onPressed,
                    child: Text(enabled
                        ? (isUrdu ? 'ترتیبات دیکھیں' : 'Review settings')
                        : (isUrdu ? 'رسائی فعال کریں' : 'Enable access')),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              enabled ? Icons.check_circle_rounded : Icons.info_outline_rounded,
              color: enabled ? AppColors.success : AppColors.warning,
            ),
          ],
        ),
      );
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: AppColors.primaryContainer.withValues(alpha: .6),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Text(text, style: AppTextStyles.bodySmall),
      );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});
  final String message;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.errorContainer,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(message,
            style: AppTextStyles.bodySmall.copyWith(color: AppColors.error)),
      );
}

BoxDecoration _decoration(BuildContext context) => BoxDecoration(
      color: context.hcSurface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: context.hcOutline),
    );
