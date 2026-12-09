import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show SynchronousFuture, mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class M4PresentationModel {
  const M4PresentationModel._(
    this._features,
    this.profiles,
    this._intercept,
    this.threshold,
    this._boosting,
  );

  static const assetPath = 'assets/m4/m4_presentation_model.json';
  static const boostingAssetPath = 'assets/m4/m4_insight_boosting.json';
  static const _requiredKeys = {
    'epds_latest',
    'epds_change',
    'mood_mean',
    'mood_change',
    'sleep_hours',
    'sleep_quality',
    'sleep_change_hours',
    'text_analyzed_days',
    'text_distress_days',
  };

  final List<_ForecastFeature> _features;
  final List<FictionalM4Profile> profiles;
  final double _intercept;
  final double threshold;
  final _BoostingForecast? _boosting;

  double? get boostingThreshold => _boosting?.threshold;

  static M4PresentationModel? _bundledModel;

  static Future<M4PresentationModel> load() {
    final model = _bundledModel;
    if (model != null) return SynchronousFuture(model);
    return _loadAssets();
  }

  static Future<M4PresentationModel> _loadAssets() async {
    final logisticJson = await rootBundle.loadString(assetPath);
    String? boostingJson;
    try {
      boostingJson = await rootBundle.loadString(boostingAssetPath);
    } on FlutterError {
      // A build may ship the original presentation model on its own.
    }
    return _bundledModel = M4PresentationModel.decode(
      logisticJson,
      boostingJson: boostingJson,
    );
  }

  factory M4PresentationModel.decode(String json, {String? boostingJson}) {
    final document = jsonDecode(json);
    if (document is! Map<String, dynamic> ||
        document['schema_version'] != 1 ||
        document['model_kind'] != 'logistic_regression' ||
        document['data_kind'] != 'synthetic_simulation_only' ||
        document['presentation_only'] != true ||
        document['deployment_eligible'] != false ||
        document['horizon_days'] != 14 ||
        document['epds_cutoff'] != 13) {
      throw const FormatException('Invalid presentation model metadata.');
    }
    final intercept = _finiteNumber(document['intercept']);
    final threshold = _finiteNumber(document['threshold']);
    final rows = document['features'];
    if (threshold <= 0 || threshold >= 1 || rows is! List) {
      throw const FormatException('Invalid presentation model parameters.');
    }
    final features = rows.map(_ForecastFeature.fromJson).toList();
    final keys = features.map((feature) => feature.key).toSet();
    if (features.length != _requiredKeys.length ||
        !keys.containsAll(_requiredKeys)) {
      throw const FormatException('Presentation inputs do not match.');
    }
    final examples = document['examples'];
    if (examples is! List || examples.isEmpty) {
      throw const FormatException('Missing fictional presentation profiles.');
    }
    final profiles = examples
        .map((example) => FictionalM4Profile._fromJson(example, features))
        .toList();
    if (profiles.map((profile) => profile.name).toSet().length !=
        profiles.length) {
      throw const FormatException('Duplicate fictional profile name.');
    }
    _BoostingForecast? boosting;
    if (boostingJson != null) {
      try {
        boosting = _BoostingForecast.decode(boostingJson, _requiredKeys);
      } on FormatException {
        // Keep the available model when the companion asset is incompatible.
      }
    }
    return M4PresentationModel._(
      List.unmodifiable(features),
      List.unmodifiable(profiles),
      intercept,
      threshold,
      boosting,
    );
  }

  double estimate(FictionalM4Profile profile) {
    if (!profiles.contains(profile)) {
      throw ArgumentError('Choose a bundled fictional profile.');
    }
    var logOdds = _intercept;
    for (final feature in _features) {
      final value = profile.inputs[feature.key] ?? feature.median;
      final standardized = (value - feature.mean) / feature.scale;
      logOdds += feature.coefficient * standardized;
    }
    return _sigmoid(logOdds);
  }

  double? estimateBoosting(FictionalM4Profile profile) {
    if (!profiles.contains(profile)) {
      throw ArgumentError('Choose a bundled fictional profile.');
    }
    return _boosting?.estimate(profile);
  }
}

double _sigmoid(double logOdds) {
  if (logOdds >= 0) return 1 / (1 + math.exp(-logOdds));
  final exponent = math.exp(logOdds);
  return exponent / (1 + exponent);
}

typedef _TreeNode = ({
  int feature,
  double split,
  int left,
  int right,
  bool missingLeft,
  double? leaf,
});
typedef _EncodedProfile = ({
  Map<String, double?> logisticInputs,
  List<double?> treeInputs,
});

class _BoostingForecast {
  const _BoostingForecast(
    this.threshold,
    this._baseline,
    this._calibrationCoefficient,
    this._calibrationIntercept,
    this._trees,
    this._profiles,
  );

  factory _BoostingForecast.decode(String json, Set<String> inputKeys) {
    final document = jsonDecode(json);
    if (document is! Map<String, dynamic> ||
        document['schema_version'] != 1 ||
        document['model_kind'] != 'histogram_gradient_boosting' ||
        document['data_kind'] != 'synthetic_simulation_only' ||
        document['presentation_only'] != true ||
        document['deployment_eligible'] != false ||
        document['clinical_validation'] != false ||
        document['horizon_days'] != 14 ||
        document['epds_cutoff'] != 13) {
      throw const FormatException('Invalid tree model metadata.');
    }
    final threshold = _finiteNumber(document['threshold']);
    final featureCount = document['feature_count'];
    final rawTrees = document['trees'];
    final rawProfiles = document['profiles'];
    if (threshold <= 0 ||
        threshold >= 1 ||
        featureCount is! int ||
        featureCount <= 0 ||
        rawTrees is! List ||
        rawTrees.isEmpty ||
        rawProfiles is! List ||
        rawProfiles.isEmpty) {
      throw const FormatException('Invalid tree model parameters.');
    }
    final trees = <List<_TreeNode>>[
      for (final tree in rawTrees) _readTree(tree, featureCount),
    ];
    final profiles = <String, _EncodedProfile>{};
    for (final row in rawProfiles) {
      if (row is! Map<String, dynamic> ||
          row['name'] is! String ||
          row['logistic_inputs'] is! Map<String, dynamic> ||
          row['encoded_inputs'] is! List) {
        throw const FormatException('Invalid tree model profile.');
      }
      final name = row['name'] as String;
      final logisticInputs = row['logistic_inputs'] as Map<String, dynamic>;
      final treeInputs = row['encoded_inputs'] as List;
      if (profiles.containsKey(name) ||
          logisticInputs.length != inputKeys.length ||
          !inputKeys.every(logisticInputs.containsKey) ||
          treeInputs.length != featureCount) {
        throw const FormatException('Invalid tree model profile inputs.');
      }
      profiles[name] = (
        logisticInputs: logisticInputs.map(
          (key, value) =>
              MapEntry(key, value == null ? null : _finiteNumber(value)),
        ),
        treeInputs: [
          for (final value in treeInputs)
            if (value == null) null else _finiteNumber(value),
        ],
      );
    }
    return _BoostingForecast(
      threshold,
      _finiteNumber(document['baseline']),
      _finiteNumber(document['raw_calibration_coefficient']),
      _finiteNumber(document['raw_calibration_intercept']),
      trees,
      profiles,
    );
  }

  static List<_TreeNode> _readTree(Object? tree, int featureCount) {
    if (tree is! List || tree.isEmpty) {
      throw const FormatException('Invalid forecast tree.');
    }
    final nodes = <_TreeNode>[];
    for (var index = 0; index < tree.length; index++) {
      final row = tree[index];
      if (row is! List || row.length != 6) {
        throw const FormatException('Invalid forecast tree node.');
      }
      final leaf = row[5];
      if (leaf != null) {
        nodes.add((
          feature: 0,
          split: 0,
          left: 0,
          right: 0,
          missingLeft: false,
          leaf: _finiteNumber(leaf),
        ));
        continue;
      }
      final feature = row[0];
      final left = row[2];
      final right = row[3];
      final missingLeft = row[4];
      if (feature is! int ||
          feature < 0 ||
          feature >= featureCount ||
          left is! int ||
          left <= index ||
          left >= tree.length ||
          right is! int ||
          right <= index ||
          right >= tree.length ||
          missingLeft is! bool) {
        throw const FormatException('Invalid forecast tree split.');
      }
      nodes.add((
        feature: feature,
        split: _finiteNumber(row[1]),
        left: left,
        right: right,
        missingLeft: missingLeft,
        leaf: null,
      ));
    }
    return nodes;
  }

  final double threshold;
  final double _baseline;
  final double _calibrationCoefficient;
  final double _calibrationIntercept;
  final List<List<_TreeNode>> _trees;
  final Map<String, _EncodedProfile> _profiles;

  double? estimate(FictionalM4Profile profile) {
    final linked = _profiles[profile.name];
    if (linked == null || !mapEquals(linked.logisticInputs, profile.inputs)) {
      return null;
    }
    var margin = _baseline;
    for (final tree in _trees) {
      var node = tree.first;
      while (node.leaf == null) {
        final value = linked.treeInputs[node.feature];
        final left = value == null ? node.missingLeft : value <= node.split;
        node = tree[left ? node.left : node.right];
      }
      margin += node.leaf!;
    }
    return _sigmoid(_calibrationCoefficient * margin + _calibrationIntercept);
  }
}

class _ForecastFeature {
  const _ForecastFeature(
    this.key,
    this.minimum,
    this.maximum,
    this.median,
    this.mean,
    this.scale,
    this.coefficient,
  );

  factory _ForecastFeature.fromJson(Object? row) {
    if (row is! Map<String, dynamic> || row['key'] is! String) {
      throw const FormatException('Invalid presentation input.');
    }
    final minimum = _finiteNumber(row['min']);
    final maximum = _finiteNumber(row['max']);
    final median = _finiteNumber(row['median']);
    final scale = _finiteNumber(row['scale']);
    if (minimum >= maximum ||
        median < minimum ||
        median > maximum ||
        scale <= 0) {
      throw const FormatException('Invalid presentation input bounds.');
    }
    return _ForecastFeature(
      row['key'] as String,
      minimum,
      maximum,
      median,
      _finiteNumber(row['mean']),
      scale,
      _finiteNumber(row['coefficient']),
    );
  }

  final String key;
  final double minimum;
  final double maximum;
  final double median;
  final double mean;
  final double scale;
  final double coefficient;
}

class FictionalM4Profile {
  const FictionalM4Profile._(this.name, this.inputs);

  factory FictionalM4Profile._fromJson(
    Object? row,
    List<_ForecastFeature> features,
  ) {
    if (row is! Map<String, dynamic> ||
        row['name'] is! String ||
        (row['name'] as String).trim().isEmpty ||
        row['inputs'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid fictional profile.');
    }
    final source = row['inputs'] as Map<String, dynamic>;
    final inputs = <String, double?>{};
    for (final feature in features) {
      final raw = source[feature.key];
      final value = raw == null ? null : _finiteNumber(raw);
      if (value != null &&
          (value < feature.minimum || value > feature.maximum)) {
        throw const FormatException('Fictional input is outside its bounds.');
      }
      inputs[feature.key] = value;
    }
    return FictionalM4Profile._(
      row['name'] as String,
      Map.unmodifiable(inputs),
    );
  }

  final String name;
  final Map<String, double?> inputs;
}

double _finiteNumber(Object? value) {
  if (value is! num || !value.isFinite) {
    throw const FormatException('Invalid numeric presentation value.');
  }
  return value.toDouble();
}

class M4PresentationForecastCard extends StatelessWidget {
  const M4PresentationForecastCard({super.key, required this.isUrdu});

  final bool isUrdu;

  @override
  Widget build(BuildContext context) => Card(
        child: ListTile(
          leading: const Icon(Icons.query_stats_outlined),
          title: Text(isUrdu ? '۱۴ دن کی پیش گوئی' : '14-day forecast'),
          subtitle: Text(isUrdu
              ? 'پریزنٹیشن کے لیے فرضی پروفائلز'
              : 'Presentation model with fictional profiles'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => _PresentationForecastScreen(isUrdu: isUrdu),
            ),
          ),
        ),
      );
}

class _PresentationForecastScreen extends StatefulWidget {
  const _PresentationForecastScreen({required this.isUrdu});

  final bool isUrdu;

  @override
  State<_PresentationForecastScreen> createState() =>
      _PresentationForecastScreenState();
}

class _PresentationForecastScreenState
    extends State<_PresentationForecastScreen> {
  late final _artifact = M4PresentationModel.load();
  int _selected = 0;

  String _text(String english, String urdu) => widget.isUrdu ? urdu : english;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(_text('14-day M4 forecast', '۱۴ دن کی ایم۴ پیش گوئی'))),
        body: SafeArea(
          child: FutureBuilder<M4PresentationModel>(
            future: _artifact,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final model = snapshot.data;
              if (model == null) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(_text(
                      'The presentation model is unavailable in this build.',
                      'اس ورژن میں پریزنٹیشن ماڈل دستیاب نہیں۔',
                    )),
                  ),
                );
              }
              return _results(context, model);
            },
          ),
        ),
      );

  Widget _results(BuildContext context, M4PresentationModel model) {
    final theme = Theme.of(context);
    final profile = model.profiles[_selected];
    final estimate = model.estimate(profile);
    final treeEstimate = model.estimateBoosting(profile);
    final treeThreshold = model.boostingThreshold;
    final treeFlag = treeEstimate != null && treeThreshold != null
        ? treeEstimate >= treeThreshold
        : null;
    final (headline, explanation) =
        _insight(estimate >= model.threshold, treeFlag);
    final colors = theme.colorScheme;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        _panel([
          Text(
            _text('For academic presentation', 'صرف تعلیمی پریزنٹیشن کے لیے'),
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 4),
          Text(_text(
            'Trained on computer-generated records. Choose a fictional profile to see what its records and forecasts suggest about an EPDS score of 13 or higher after 14 days.',
            'ماڈلز کی تربیت کمپیوٹر سے بنائے گئے ریکارڈز پر ہوئی ہے۔ فرضی پروفائل منتخب کریں اور دیکھیں کہ ریکارڈز اور پیش گوئی ۱۴ دن بعد ای پی ڈی ایس اسکور ۱۳ یا اس سے زیادہ ہونے کے بارے میں کیا بتاتے ہیں۔',
          )),
        ]),
        const SizedBox(height: 16),
        Text(_text('Fictional profile', 'فرضی پروفائل'),
            style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (var index = 0; index < model.profiles.length; index++)
              ChoiceChip(
                label: Text(_text(
                    model.profiles[index].name, 'فرضی مثال ${index + 1}')),
                selected: _selected == index,
                onSelected: (_) => setState(() => _selected = index),
              ),
          ],
        ),
        const SizedBox(height: 16),
        _panel([
          Text(headline, style: theme.textTheme.titleLarge),
          const SizedBox(height: 6),
          Text(explanation),
          const SizedBox(height: 14),
          Text(_text('What the records show', 'ریکارڈز کیا بتاتے ہیں'),
              style: theme.textTheme.titleMedium),
          ..._evidence(profile.inputs),
        ], color: colors.primaryContainer),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: ExpansionTile(
            title: Text(_text('Model details', 'ماڈلز کی تفصیل')),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _modelValues(
                _text('Logistic regression', 'لاجسٹک ریگریشن'),
                estimate,
                model.threshold,
              ),
              if (treeEstimate != null && treeThreshold != null)
                _modelValues(
                  _text('Gradient boosting', 'گریڈینٹ بوسٹنگ'),
                  treeEstimate,
                  treeThreshold,
                ),
              const SizedBox(height: 8),
              Text(treeFlag == null
                  ? _text(
                      'The logistic model uses screening, mood, sleep and text patterns.',
                      'لاجسٹک ماڈل اسکریننگ، موڈ، نیند اور متن کے اشارے استعمال کرتا ہے۔')
                  : _text(
                      'Both models estimate the same follow-up screening result, with a separate decision cutoff for each. The tree model also uses additional fictional background information.',
                      'دونوں ماڈل اگلی اسکریننگ کے ایک ہی نتیجے کا اندازہ لگاتے ہیں۔ ہر ماڈل کی الگ فیصلہ جاتی حد ہے۔ ٹری ماڈل اضافی فرضی پس منظر کی معلومات بھی استعمال کرتا ہے۔')),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _panel([
          Text(_text('Inputs for this example', 'اس مثال کے اشارے'),
              style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          _value(_text('Latest EPDS score', 'تازہ ای پی ڈی ایس اسکور'),
              profile.inputs['epds_latest']),
          _value(_text('EPDS score change', 'ای پی ڈی ایس اسکور میں تبدیلی'),
              profile.inputs['epds_change'],
              signed: true),
          _value(_text('Average mood (1–5)', 'اوسط موڈ (۱ تا ۵)'),
              profile.inputs['mood_mean']),
          _value(_text('Mood change', 'موڈ میں تبدیلی'),
              profile.inputs['mood_change'],
              signed: true),
          _value(_text('Average sleep hours', 'اوسط نیند کے گھنٹے'),
              profile.inputs['sleep_hours']),
          _value(_text('Sleep quality (1–5)', 'نیند کا معیار (۱ تا ۵)'),
              profile.inputs['sleep_quality']),
          _value(_text('Change in sleep hours', 'نیند کے گھنٹوں میں تبدیلی'),
              profile.inputs['sleep_change_hours'],
              signed: true),
          _value(_text('Days with text checked', 'متن دیکھنے کے دن'),
              profile.inputs['text_analyzed_days']),
          _value(_text('Days with distress cues', 'پریشانی کے اشاروں والے دن'),
              profile.inputs['text_distress_days']),
        ]),
      ],
    );
  }

  (String, String) _insight(bool logisticFlag, bool? treeFlag) {
    if (treeFlag == null) {
      return logisticFlag
          ? (
              _text('One model flags this example',
                  'ایک ماڈل اس مثال کی نشاندہی کرتا ہے'),
              _text(
                  'The logistic model reached its cutoff for a higher follow-up screening score. A second estimate is unavailable for this profile.',
                  'اگلی اسکریننگ میں زیادہ اسکور کے لیے لاجسٹک ماڈل اپنی حد تک پہنچا۔ اس پروفائل کے لیے دوسرا اندازہ دستیاب نہیں۔'),
            )
          : (
              _text('One model is available', 'ایک ماڈل دستیاب ہے'),
              _text(
                  'The logistic estimate is below its cutoff. A second estimate is unavailable for this profile.',
                  'لاجسٹک اندازہ اپنی حد سے کم ہے۔ اس پروفائل کے لیے دوسرا اندازہ دستیاب نہیں۔'),
            );
    }
    if (logisticFlag != treeFlag) {
      return (
        _text('The models give different signals', 'ماڈلز کے اشارے مختلف ہیں'),
        _text(
            'Only one model reached its cutoff for a higher follow-up screening score. The forecast for this example is uncertain.',
            'اگلی اسکریننگ میں زیادہ اسکور کے لیے صرف ایک ماڈل اپنی حد تک پہنچا۔ اس مثال کی پیش گوئی میں غیر یقینی ہے۔'),
      );
    }
    return logisticFlag
        ? (
            _text('Both models flag this example',
                'دونوں ماڈل اس مثال کی نشاندہی کرتے ہیں'),
            _text(
                'Both estimates reached their cutoffs for an EPDS score of 13 or higher at the next screening in 14 days.',
                '۱۴ دن بعد اگلی اسکریننگ میں ۱۳ یا اس سے زیادہ ای پی ڈی ایس اسکور کے لیے دونوں اندازے اپنی حد تک پہنچے۔'),
          )
        : (
            _text('Both estimates are below their cutoffs',
                'دونوں اندازے اپنی حدود سے کم ہیں'),
            _text(
                'For this fictional profile, both estimates are below the cutoffs for flagging a higher follow-up score.',
                'اس فرضی پروفائل میں اگلی اسکریننگ کے زیادہ اسکور کے لیے دونوں اندازے اپنی مقررہ حدود سے کم ہیں۔'),
          );
  }

  List<Widget> _evidence(Map<String, double?> inputs) {
    final epds = inputs['epds_latest'];
    final epdsChange = inputs['epds_change'];
    final mood = inputs['mood_mean'];
    final moodChange = inputs['mood_change'];
    final sleep = inputs['sleep_hours'];
    final sleepChange = inputs['sleep_change_hours'];
    final textDays = inputs['text_analyzed_days'];
    final distressDays = inputs['text_distress_days'];
    return [
      if (epds != null)
        _evidenceLine(
          _text('Latest EPDS: ${_number(epds)} out of 30',
              'تازہ ای پی ڈی ایس: ۳۰ میں سے ${_number(epds)}'),
          epdsChange,
          'points',
          'پوائنٹس',
        ),
      if (mood != null)
        _evidenceLine(
          _text('Average mood: ${_number(mood)} out of 5',
              'اوسط موڈ: ۵ میں سے ${_number(mood)}'),
          moodChange,
          'points',
          'پوائنٹس',
        ),
      if (sleep != null)
        _evidenceLine(
          _text('Average sleep: ${_number(sleep)} hours',
              'اوسط نیند: ${_number(sleep)} گھنٹے'),
          sleepChange,
          'hours',
          'گھنٹے',
        ),
      if (textDays != null && distressDays != null && textDays > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_text(
            'Distress cues appeared on ${_number(distressDays)} of ${_number(textDays)} days with text records.',
            'متن کے ${_number(textDays)} دنوں میں سے ${_number(distressDays)} دن پریشانی کے اشارے ملے۔',
          )),
        ),
    ];
  }

  Widget _evidenceLine(
      String level, double? change, String unit, String unitUrdu) {
    final String previous;
    if (change == null) {
      previous = '';
    } else if (change == 0) {
      previous = _text(' · no recorded change', ' · کوئی درج شدہ تبدیلی نہیں');
    } else {
      final magnitude = _number(change.abs());
      previous = change > 0
          ? _text(' · up $magnitude $unit', ' · $magnitude $unitUrdu اضافہ')
          : _text(' · down $magnitude $unit', ' · $magnitude $unitUrdu کمی');
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text('$level$previous'),
    );
  }

  Widget _modelValues(String name, double probability, double threshold) {
    final estimate = '${(probability * 100).toStringAsFixed(1)}%';
    final cutoff = '${(threshold * 100).toStringAsFixed(1)}%';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(_text('$name: $estimate (cutoff $cutoff)',
          '$name: $estimate (حد $cutoff)')),
    );
  }

  String _number(double value) => value.toStringAsFixed(value % 1 == 0 ? 0 : 1);

  Widget _panel(List<Widget> children, {Color? color}) => Card(
        color: color,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      );

  Widget _value(String label, double? value, {bool signed = false}) {
    final formatted = value == null
        ? _text('Unavailable', 'دستیاب نہیں')
        : '${signed && value > 0 ? '+' : ''}${value.toStringAsFixed(value % 1 == 0 ? 0 : 1)}';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text('$label · $formatted'),
    );
  }
}
