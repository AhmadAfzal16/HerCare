import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/theme_ext.dart';
import '../../providers/auth_provider.dart';
import '../../providers/language_provider.dart';
import '../crisis/care_directory_screen.dart';

enum SupportSuggestion { mood, sleep, practical, screening }

enum _Action { exercise, content, care }

/// Offers support after a successful save while the entry's page is visible.
Future<void> showSupportSuggestion(
  BuildContext context,
  SupportSuggestion suggestion,
) async {
  if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
  final auth = context.read<AuthProvider?>();
  final owner = auth?.user?.id;
  if (auth != null && auth.user?.isMother != true) return;
  final isSleep = suggestion == SupportSuggestion.sleep;
  final isScreening = suggestion == SupportSuggestion.screening;
  final exercise = isSleep
      ? '${AppRoutes.meditation}?id=body_scan'
      : '${AppRoutes.breathing}?id=diaphragmatic';
  final category = suggestion == SupportSuggestion.mood || isSleep
      ? 'soothing'
      : 'psychoeducation';
  final action = await showModalBottomSheet<_Action>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: context.hcSurface,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (sheetContext) {
      final ur = sheetContext.watch<LanguageProvider>().isUrdu;
      String tr(String en, String urdu) => ur ? urdu : en;
      final (title, message) = switch (suggestion) {
        SupportSuggestion.mood => (
            tr('Take a moment for yourself', 'اپنے لیے کچھ وقت نکالیں'),
            tr('Would a short guided breathing exercise or calming content help right now?',
                'کیا ابھی سانس کی مختصر رہنمائی والی مشق یا پرسکون مواد آپ کے لیے مددگار ہوگا؟'),
          ),
        SupportSuggestion.sleep => (
            tr('Make time to wind down', 'آرام کے لیے وقت نکالیں'),
            tr('Try a gentle body scan or explore calming content when you have a moment.',
                'جب وقت ملے تو جسم کو آرام دینے کی ہلکی مشق کریں یا پرسکون مواد دیکھیں۔'),
          ),
        SupportSuggestion.practical => (
            tr('Find a little support', 'تھوڑی مدد حاصل کریں'),
            tr('If today feels demanding, you can take a short pause and explore resources for getting support.',
                'اگر آج کا دن مشکل لگ رہا ہے تو مختصر وقفہ لیں اور مدد حاصل کرنے کے وسائل دیکھیں۔'),
          ),
        SupportSuggestion.screening => (
            tr('Talk with a healthcare professional',
                'کسی طبی ماہر سے بات کریں'),
            tr('Your check-in suggests it may help to talk with a healthcare professional. You can also try a brief calming exercise while arranging support.',
                'آپ کی جانچ سے لگتا ہے کہ طبی ماہر سے گفتگو مددگار ہو سکتی ہے۔ مدد کا انتظام کرتے ہوئے آپ سکون کی مختصر مشق بھی کر سکتی ہیں۔'),
          ),
      };
      final theme = Theme.of(sheetContext);
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    isScreening
                        ? Icons.health_and_safety_outlined
                        : isSleep
                            ? Icons.nightlight_outlined
                            : Icons.spa_outlined,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
              ]),
              const SizedBox(height: 8),
              Text(message,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: sheetContext.hcTextSecondary)),
              const SizedBox(height: 16),
              if (isScreening) ...[
                FilledButton.icon(
                  onPressed: () => Navigator.pop(sheetContext, _Action.care),
                  icon: const Icon(Icons.health_and_safety_outlined),
                  label: Text(tr(
                      'Find professional support', 'پیشہ ورانہ مدد تلاش کریں')),
                ),
                const SizedBox(height: 8),
              ],
              if (isScreening)
                OutlinedButton.icon(
                  onPressed: () =>
                      Navigator.pop(sheetContext, _Action.exercise),
                  icon: const Icon(Icons.self_improvement),
                  label: Text(tr('Open guided belly breathing',
                      'پیٹ سے سانس کی مشق کھولیں')),
                )
              else
                FilledButton.icon(
                  onPressed: () =>
                      Navigator.pop(sheetContext, _Action.exercise),
                  icon: const Icon(Icons.self_improvement),
                  label: Text(isSleep
                      ? tr('Open guided body scan', 'جسم کے آرام کی مشق کھولیں')
                      : tr('Open guided belly breathing',
                          'پیٹ سے سانس کی مشق کھولیں')),
                ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(sheetContext, _Action.content),
                icon: const Icon(Icons.video_library_outlined),
                label: Text(
                    tr('Explore suggested content', 'تجویز کردہ مواد دیکھیں')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(sheetContext),
                child: Text(tr('Not now', 'ابھی نہیں')),
              ),
            ],
          ),
        ),
      );
    },
  );

  if (action == null ||
      !context.mounted ||
      ModalRoute.of(context)?.isCurrent != true ||
      (auth != null &&
          (auth.user?.id != owner || auth.user?.isMother != true))) {
    return;
  }
  final router = GoRouter.of(context);
  switch (action) {
    case _Action.exercise:
      await router.push<void>(exercise);
    case _Action.content:
      await router.push<void>('${AppRoutes.content}?category=$category');
    case _Action.care:
      final navigator = Navigator.of(context);
      await navigator.push(MaterialPageRoute<void>(
        builder: (_) => CareDirectoryScreen(onUrgentHelp: () {
          navigator.pop();
          router.push<void>(AppRoutes.crisis);
        }),
      ));
  }
}
