import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/language_provider.dart';
import 'calm_tools.dart';

class CbtExerciseScreen extends StatelessWidget {
  const CbtExerciseScreen({super.key, required this.activityId});

  final String activityId;

  @override
  Widget build(BuildContext context) {
    final tool = CalmTool.fromId(activityId);
    return CalmToolScreen(
      key: ValueKey(tool),
      tool: tool,
      optionalWorksheet: tool == CalmTool.grounding
          ? null
          : _PrivateWorksheet(activityId: tool.activityId),
    );
  }
}

class _PrivateWorksheet extends StatelessWidget {
  const _PrivateWorksheet({required this.activityId});

  final String activityId;

  List<(String, String)> get _prompts {
    return switch (activityId) {
      'behavior_plan' => const [
          (
            'What is one small thing that would support you today?',
            'آج کون سا ایک چھوٹا کام آپ کو سہارا دے گا؟'
          ),
          (
            'Make it smaller and achievable in ten minutes.',
            'اسے مزید چھوٹا اور دس منٹ میں قابلِ عمل بنائیں۔'
          ),
          ('When and where will you try it?', 'آپ اسے کب اور کہاں کریں گی؟'),
          (
            'Who or what could make it easier?',
            'کون یا کیا اسے آسان بنا سکتا ہے؟'
          ),
        ],
      _ => positiveReflectionPrompts,
    };
  }

  @override
  Widget build(BuildContext context) {
    final isUrdu = context.watch<LanguageProvider>().isUrdu;
    final prompts = _prompts;
    return ExpansionTile(
      maintainState: true,
      leading: const Icon(Icons.edit_outlined),
      title: Text(isUrdu ? 'اختیاری ذاتی تحریر' : 'Optional private worksheet'),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      children: [
        Text(
          isUrdu
              ? 'یہ جوابات صرف اس اسکرین پر رہتے ہیں اور اسے چھوڑنے پر مٹ جاتے ہیں۔'
              : 'These answers stay on this screen and disappear when you leave.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        for (final (index, (english, urdu)) in prompts.indexed) ...[
          const SizedBox(height: 16),
          Text(isUrdu ? urdu : english),
          const SizedBox(height: 6),
          TextField(
            key: ValueKey('cbt-answer-$index'),
            enableIMEPersonalizedLearning: false,
            autocorrect: false,
            enableSuggestions: false,
            minLines: 2,
            maxLines: 5,
            maxLength: 500,
            decoration: InputDecoration(
              hintText: isUrdu ? 'اختیاری جواب' : 'Optional answer',
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ],
    );
  }
}
