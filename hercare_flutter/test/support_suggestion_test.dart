import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hercare/core/routing/app_router.dart';
import 'package:hercare/presentation/wellbeing/support_suggestion.dart';
import 'package:hercare/providers/language_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('suggestion opens the right exercise and curated content',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'en'});
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(
            onPressed: () =>
                showSupportSuggestion(context, SupportSuggestion.mood),
            child: const Text('Save journal entry'),
          ),
        ),
      ),
      for (final path in [AppRoutes.breathing, AppRoutes.content])
        GoRoute(
          path: path,
          builder: (_, state) => Scaffold(body: Text(state.uri.toString())),
        ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => LanguageProvider(),
      child: MaterialApp.router(routerConfig: router),
    ));

    await tester.tap(find.text('Save journal entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open guided belly breathing'));
    await tester.pumpAndSettle();
    expect(
        find.text('${AppRoutes.breathing}?id=diaphragmatic'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save journal entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Explore suggested content'));
    await tester.pumpAndSettle();
    expect(find.text('${AppRoutes.content}?category=soothing'), findsOneWidget);
  });
}
