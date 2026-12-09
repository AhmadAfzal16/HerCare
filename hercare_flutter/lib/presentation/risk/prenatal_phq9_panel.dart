import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/models/risk_models.dart';
import '../../providers/risk_provider.dart';

class PrenatalPhq9Panel extends StatefulWidget {
  const PrenatalPhq9Panel({
    super.key,
    required this.provider,
    required this.isUrdu,
  });

  final RiskProvider provider;
  final bool isUrdu;

  @override
  State<PrenatalPhq9Panel> createState() => _PrenatalPhq9PanelState();
}

class _PrenatalPhq9PanelState extends State<PrenatalPhq9Panel> {
  bool _loading = false;
  bool _loadFailed = false;

  String _t(String english, String urdu) => widget.isUrdu ? urdu : english;

  Future<void> _load() async {
    if (_loading || widget.provider.bachpanContext != null) return;
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    final loaded = await widget.provider.loadBachpanContext();
    if (mounted) {
      setState(() {
        _loading = false;
        _loadFailed = !loaded;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final saved = widget.provider.bachpanContext;
    return Card(
      child: ExpansionTile(
        title: Text(_t('Optional pregnancy PHQ-9 record',
            'حمل کے دوران PHQ-9 کا اختیاری ریکارڈ')),
        subtitle: Text(_t('Add an existing result for follow-up suggestions.',
            'اگلی جانچ کی تجاویز کے لیے پہلے سے موجود نتیجہ درج کریں۔')),
        onExpansionChanged: (expanded) {
          if (expanded) _load();
        },
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        childrenPadding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
        children: [
          if (saved != null)
            _PrenatalPhq9Form(
              key: ObjectKey(saved),
              provider: widget.provider,
              saved: saved,
              isUrdu: widget.isUrdu,
            )
          else if (_loading)
            const Center(child: CircularProgressIndicator())
          else ...[
            if (_loadFailed)
              Text(_t('Could not load the pregnancy record.',
                  'حمل کا ریکارڈ دستیاب نہیں ہو سکا۔')),
            TextButton(
              onPressed: _load,
              child: Text(_loadFailed
                  ? _t('Try again', 'دوبارہ کوشش کریں')
                  : _t('Load pregnancy record', 'حمل کا ریکارڈ دیکھیں')),
            ),
          ],
        ],
      ),
    );
  }
}

class _PrenatalPhq9Form extends StatefulWidget {
  const _PrenatalPhq9Form({
    super.key,
    required this.provider,
    required this.saved,
    required this.isUrdu,
  });

  final RiskProvider provider;
  final M4BachpanContext saved;
  final bool isUrdu;

  @override
  State<_PrenatalPhq9Form> createState() => _PrenatalPhq9FormState();
}

class _PrenatalPhq9FormState extends State<_PrenatalPhq9Form> {
  final _formKey = GlobalKey<FormState>();
  late final _score = TextEditingController(
    text: widget.saved.prenatalScore?.toString() ?? '',
  );
  late DateTime? _birthDate = widget.saved.birthDate;
  late DateTime? _prenatalDate = widget.saved.prenatalDate;
  String? _dateError;

  String _t(String english, String urdu) => widget.isUrdu ? urdu : english;

  DateTime get _today => DateUtils.dateOnly(
        DateTime.tryParse(widget.provider.m4?['as_of']?.toString() ?? '') ??
            DateTime.now(),
      );

  static DateTime _daysBefore(DateTime date, int days) =>
      DateTime(date.year, date.month, date.day - days);

  static bool _validPrenatalDay(DateTime prenatal, DateTime birth) =>
      prenatal.isBefore(birth) && !prenatal.isBefore(_daysBefore(birth, 294));

  @override
  void dispose() {
    _score.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool birth}) async {
    final birthDate = _birthDate;
    if (!birth && birthDate == null) return;
    final today = _today;
    final earliest = _daysBefore(birth ? today : birthDate!, birth ? 365 : 294);
    final latest = birth ? today : _daysBefore(birthDate!, 1);
    final current = birth ? birthDate : _prenatalDate;
    final date = await showDatePicker(
      context: context,
      firstDate: earliest,
      lastDate: latest,
      initialDate: current != null &&
              !current.isBefore(earliest) &&
              !current.isAfter(latest)
          ? current
          : latest,
    );
    if (!mounted || date == null) return;
    setState(() {
      _dateError = null;
      if (birth) {
        _birthDate = date;
        final prenatal = _prenatalDate;
        if (prenatal != null && !_validPrenatalDay(prenatal, date)) {
          _prenatalDate = null;
        }
      } else {
        _prenatalDate = date;
      }
    });
  }

  Future<void> _save({bool clear = false}) async {
    var record = const M4BachpanContext.empty();
    if (!clear) {
      final birth = _birthDate;
      final prenatal = _prenatalDate;
      final today = _today;
      final datesValid = birth != null &&
          prenatal != null &&
          !birth.isAfter(today) &&
          !birth.isBefore(_daysBefore(today, 365)) &&
          _validPrenatalDay(prenatal, birth);
      setState(() {
        _dateError = datesValid
            ? null
            : _t(
                'Choose a birth date within the past year and a PHQ-9 date from that pregnancy.',
                'گزشتہ ایک سال کے اندر پیدائش کی تاریخ اور اسی حمل کے دوران PHQ-9 کی تاریخ منتخب کریں۔',
              );
      });
      if (!_formKey.currentState!.validate() || !datesValid) return;
      record = M4BachpanContext(
        birthDate: birth,
        prenatalDate: prenatal,
        prenatalScore: int.parse(_score.text),
      );
    }
    final accountId = widget.provider.accountId;
    final provider = widget.provider;
    final messenger = ScaffoldMessenger.of(context);
    final success = clear
        ? _t('Pregnancy record removed.', 'حمل کا ریکارڈ حذف ہو گیا۔')
        : _t('Pregnancy record saved.', 'حمل کا ریکارڈ محفوظ ہو گیا۔');
    final failure = _t('Could not update the pregnancy record.',
        'حمل کا ریکارڈ تبدیل نہیں ہو سکا۔');
    final saved = await provider.saveBachpanContext(record);
    if (!messenger.mounted || provider.accountId != accountId) return;
    messenger.showSnackBar(SnackBar(
      content: Text(saved ? success : failure),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final disabled = widget.provider.loading ||
        widget.provider.savingDetails ||
        widget.provider.working;
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_t(
            'Enter your baby’s birth date and the date and total from a PHQ-9 you completed during this pregnancy.',
            'بچے کی تاریخ پیدائش اور اسی حمل کے دوران مکمل کیے گئے PHQ-9 کی تاریخ اور مجموعی اسکور درج کریں۔',
          )),
          const SizedBox(height: 12),
          _dateButton(
            label: _t('Baby’s birth date', 'بچے کی تاریخ پیدائش'),
            date: _birthDate,
            onPressed: disabled ? null : () => _pickDate(birth: true),
          ),
          _dateButton(
            label: _t(
                'PHQ-9 date during pregnancy', 'حمل کے دوران PHQ-9 کی تاریخ'),
            date: _prenatalDate,
            onPressed: disabled || _birthDate == null
                ? null
                : () => _pickDate(birth: false),
          ),
          if (_dateError != null)
            Text(_dateError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          const SizedBox(height: 6),
          TextFormField(
            key: const ValueKey('prenatal-phq9-total'),
            controller: _score,
            enabled: !disabled,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(2),
            ],
            decoration: InputDecoration(
              labelText: _t(
                  'Recorded PHQ-9 total', 'ریکارڈ شدہ PHQ-9 کا مجموعی اسکور'),
            ),
            validator: (value) {
              final score = int.tryParse(value ?? '');
              return score == null || score < 0 || score > 27
                  ? _t('Enter the recorded total from 0 to 27.',
                      'ریکارڈ شدہ مجموعی اسکور ۰ سے ۲۷ تک درج کریں۔')
                  : null;
            },
          ),
          const SizedBox(height: 14),
          FilledButton(
            onPressed: disabled ? null : _save,
            child:
                Text(_t('Save pregnancy record', 'حمل کا ریکارڈ محفوظ کریں')),
          ),
          if (widget.saved.birthDate != null)
            TextButton(
              onPressed: disabled ? null : () => _save(clear: true),
              child: Text(_t('Remove saved record', 'محفوظ ریکارڈ حذف کریں')),
            ),
        ],
      ),
    );
  }

  Widget _dateButton({
    required String label,
    required DateTime? date,
    required VoidCallback? onPressed,
  }) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label),
          OutlinedButton.icon(
            onPressed: onPressed,
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(date == null
                ? _t('Choose date', 'تاریخ منتخب کریں')
                : MaterialLocalizations.of(context).formatMediumDate(date)),
          ),
          const SizedBox(height: 8),
        ],
      );
}
