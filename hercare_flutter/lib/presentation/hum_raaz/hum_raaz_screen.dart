import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../../core/routing/app_router.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/theme_ext.dart';
import '../../data/models/chatbot_models.dart';
import '../../providers/language_provider.dart';
import '../../services/chatbot_service.dart';
import '../wellbeing/support_suggestion.dart';
import 'offline_support.dart';

/// Separate from guardian messaging; routes key private state by account.
/// Offline text is memory-only and is never queued for automatic upload.
class HumRaazScreen extends StatefulWidget {
  const HumRaazScreen({super.key, this.service});
  final ChatbotService? service;
  @override
  State<HumRaazScreen> createState() => _HumRaazScreenState();
}

class _HumRaazScreenState extends State<HumRaazScreen> {
  late final ChatbotService _service;
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  ChatbotStatus? _status;
  ChatbotSession? _session;
  List<ChatbotSession> _sessions = [];
  List<ChatbotMessage> _messages = [];
  final Map<String, List<ChatbotMessage>> _cache = {};
  _PendingSend? _pending;
  String? _languageOverride, _error, _messageCursor, _sessionCursor;
  bool _loading = true,
      _sending = false,
      _offline = false,
      _offlineUrgent = false;
  int _epoch = 0;
  String get _language =>
      _languageOverride ??
      (context.read<LanguageProvider>().isUrdu ? 'ur' : 'en');
  String _t(String en, String ur, String roman) =>
      OfflineSupport.text(_language, en, ur, roman);

  void _remember(String sessionId) {
    _cache.remove(sessionId);
    _cache[sessionId] = List.of(_messages.length > 300
        ? _messages.sublist(_messages.length - 300)
        : _messages);
    while (_cache.length > 12) {
      _cache.remove(_cache.keys.first);
    }
  }

  @override
  void initState() {
    super.initState();
    _service = widget.service ?? ChatbotService();
    WidgetsBinding.instance.addPostFrameCallback((_) => _connect());
  }

  Future<void> _connect() async {
    if (!mounted || _sending) return;
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final status = await _service.status();
      final history = await _service.sessions();
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _status = status;
        _sessions = List.of(history.sessions);
        _sessionCursor = history.hasMore ? history.nextCursor : null;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loading = false;
        _status = null;
        _error = _t(
            'Server unavailable. Retry or choose limited offline support.',
            'سرور دستیاب نہیں۔ دوبارہ کوشش یا محدود آف لائن مدد منتخب کریں۔',
            'Server available nahi. Retry ya limited offline support chunein.');
      });
    }
  }

  void _scrollEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut);
        }
      });

  Future<void> _send() async {
    if (_sending || _loading) return;
    final text = _pending?.text ?? _controller.text.trim();
    if (text.isEmpty) return;
    if (_offline) {
      final urgent = _offlineUrgent || OfflineSupport.needsImmediateHelp(text);
      setState(() {
        _offlineUrgent = urgent;
        _messages.addAll([
          ChatbotMessage(
              id: ChatbotService.requestId(),
              role: 'user',
              content: text,
              language: _language,
              createdAt: DateTime.now()),
          ChatbotMessage(
              id: ChatbotService.requestId(),
              role: 'assistant',
              content: OfflineSupport.reply(_language, urgent: urgent),
              language: _language,
              createdAt: DateTime.now(),
              metadata: {'mode': 'offline_support', 'requires_help': urgent}),
        ]);
        if (_messages.length > 100) {
          _messages.removeRange(0, _messages.length - 100);
        }
        _controller.clear();
      });
      _scrollEnd();
      return;
    }
    if (_status?.available != true) return;
    final pending =
        _pending ?? _PendingSend(text, _language, ChatbotService.requestId());
    final epoch = _epoch;
    setState(() {
      _sending = true;
      _pending = pending;
      _error = null;
    });
    try {
      final session =
          _session ?? await _service.createSession(pending.language);
      if (!mounted || epoch != _epoch) return;
      _session = session;
      final result = await _service.send(session.id,
          message: pending.text,
          language: pending.language,
          requestId: pending.id);
      if (!mounted || epoch != _epoch) return;
      if (result.status != 'complete') {
        if (result.supportSuggested && !result.requiresHelp) {
          unawaited(showSupportSuggestion(context, SupportSuggestion.mood));
        }
        throw const FormatException('Reply not completed');
      }
      setState(() {
        for (final message in result.messages) {
          if (!_messages.any((item) => item.id == message.id)) {
            _messages.add(
                message.role == 'assistant' && message.metadata.isEmpty
                    ? ChatbotMessage(
                        id: message.id,
                        role: message.role,
                        content: message.content,
                        language: message.language,
                        createdAt: message.createdAt,
                        metadata: result.reply)
                    : message);
          }
        }
        _remember(session.id);
        if (!_sessions.any((item) => item.id == session.id)) {
          _sessions.insert(0, session);
        }
        _pending = null;
        _controller.clear();
        _sending = false;
      });
      _scrollEnd();
      if (result.requiresHelp) {
        if (ModalRoute.isCurrentOf(context) == true) {
          unawaited(context.push(AppRoutes.crisis,
              extra: ImmediateHelpEntry.withGrounding));
        }
      } else if (result.supportSuggested) {
        unawaited(showSupportSuggestion(context, SupportSuggestion.mood));
      }
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _sending = false;
        _error = _t(
            'Reply not confirmed. The message may have reached the server. Retry uses the same request; nothing is automatically resent.',
            'جواب کی تصدیق نہیں ہوئی۔ پیغام سرور تک پہنچا ہو سکتا ہے۔ دوبارہ کوشش اسی درخواست سے ہوگی؛ خودکار ارسال نہیں ہوگا۔',
            'Reply confirm nahi hua. Message server tak pohancha ho sakta hai. Retry usi request se hogi; automatic resend nahi hota.');
      });
    }
  }

  void _newConversation({bool offline = false}) {
    if (_sending) return;
    ++_epoch;
    setState(() {
      _session = null;
      _messages = [];
      _pending = null;
      _error = null;
      _offline = offline;
      _offlineUrgent = false;
      _messageCursor = null;
      _loading = false;
      _controller.clear();
    });
  }

  Future<void> _openSession(ChatbotSession session) async {
    if (_sending) return;
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final history = await _service.messages(session.id);
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _session = session;
        _messages = List.of(history.messages);
        _remember(session.id);
        _messageCursor = history.hasMore ? history.nextCursor : null;
        _offline = false;
        _pending = null;
        _controller.clear();
        _loading = false;
      });
      _scrollEnd();
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      setState(() {
        _loading = false;
        _status = null;
        _error = _t(
            'History could not refresh. Any cached copy is read-only until the server reconnects.',
            'گفتگو تازہ نہیں ہو سکی۔ سرور سے رابطے تک عارضی نقل صرف پڑھی جا سکتی ہے۔',
            'History refresh nahi hui. Cached copy server reconnect honay tak sirf parhi ja sakti hai.');
        if (_cache[session.id] != null) {
          _session = session;
          _messages = List.of(_cache[session.id]!);
          _offline = false;
          _pending = null;
          _controller.clear();
          _messageCursor = null;
        }
      });
    }
  }

  Future<void> _older() async {
    if (_session == null || _messageCursor == null || _loading || _sending) {
      return;
    }
    final epoch = _epoch;
    setState(() {
      _loading = true;
    });
    try {
      final history =
          await _service.messages(_session!.id, before: _messageCursor);
      if (!mounted || epoch != _epoch) return;
      setState(() {
        final ids = _messages.map((item) => item.id).toSet();
        _messages.insertAll(
            0, history.messages.where((item) => !ids.contains(item.id)));
        _messageCursor = history.hasMore ? history.nextCursor : null;
        _loading = false;
        _remember(_session!.id);
      });
    } catch (_) {
      if (mounted && epoch == _epoch) {
        setState(() {
          _loading = false;
          _error = _t('Earlier messages unavailable.',
              'پرانے پیغامات دستیاب نہیں۔', 'Purane messages available nahi.');
        });
      }
    }
  }

  Future<void> _showHistory() async {
    if (_sending) return;
    await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
            child: SizedBox(
                height: MediaQuery.sizeOf(sheetContext).height * .65,
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  Text(
                      _t('Private conversation history', 'نجی گفتگو کی تاریخ',
                          'Private conversation history'),
                      style: Theme.of(context).textTheme.titleMedium),
                  if (_sessions.isEmpty)
                    Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(_t(
                            'No saved conversations yet.',
                            'ابھی کوئی محفوظ گفتگو نہیں۔',
                            'Abhi koi saved conversation nahi.'))),
                  for (final session in _sessions)
                    ListTile(
                        leading: const Icon(Icons.chat_bubble_outline),
                        title: Text(
                            '${session.createdAt.toLocal().year}-${session.createdAt.toLocal().month.toString().padLeft(2, '0')}-${session.createdAt.toLocal().day.toString().padLeft(2, '0')}'),
                        subtitle: Text(session.language),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _openSession(session);
                        }),
                  if (_sessionCursor != null)
                    TextButton(
                        onPressed: () async {
                          Navigator.pop(sheetContext);
                          try {
                            final more =
                                await _service.sessions(before: _sessionCursor);
                            if (!mounted) return;
                            setState(() {
                              _sessions.addAll(more.sessions.where((item) =>
                                  !_sessions.any((old) => old.id == item.id)));
                              _sessionCursor =
                                  more.hasMore ? more.nextCursor : null;
                            });
                            if (mounted) _showHistory();
                          } catch (_) {
                            if (mounted) {
                              setState(() {
                                _error = _t(
                                    'History unavailable.',
                                    'گفتگو کی تاریخ دستیاب نہیں۔',
                                    'History available nahi.');
                              });
                            }
                          }
                        },
                        child: Text(_t('Load more conversations', 'مزید گفتگو',
                            'Mazeed conversations'))),
                ]))));
  }

  Future<void> _delete() async {
    final session = _session;
    if (session == null || _sending) return;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
                scrollable: true,
                title: Text(_t('Delete this conversation?',
                    'یہ گفتگو حذف کریں؟', 'Yeh conversation delete karein?')),
                content: Text(_t(
                    'This removes this conversation from your server history, not your health records.',
                    'یہ گفتگو سرور سے حذف ہوگی، صحت کے ریکارڈ نہیں۔',
                    'Yeh conversation server history se delete hogi, health records nahi.')),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: Text(_t('Cancel', 'منسوخ', 'Cancel'))),
                  TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(_t('Delete', 'حذف', 'Delete')))
                ]));
    if (!mounted || confirmed != true) return;
    setState(() {
      _loading = true;
    });
    try {
      await _service.deleteSession(session.id);
      if (!mounted) return;
      _cache.remove(session.id);
      _sessions.removeWhere((item) => item.id == session.id);
      _newConversation();
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = _t('Deletion was not confirmed.',
              'حذف ہونے کی تصدیق نہیں ہوئی۔', 'Delete confirm nahi hua.');
        });
      }
    }
  }

  Future<void> _consent(bool enabled) async {
    if (_sending || _loading || _offline) return;
    if (enabled) {
      final agreed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                  scrollable: true,
                  title: Text(_t(
                      'Use aggregate health context?',
                      'مجموعی صحت کے اسکور استعمال کریں؟',
                      'Aggregate health context use karein?')),
                  content: Text(_t(
                      'Optional: Hum-Raaz may read recorded mood, screening scores, research-only risk estimates and aggregate journal sentiment scores to adapt support. These are not diagnoses. Raw journal text, audio, guardian messages and phone notifications are excluded. Chat history is saved for continuity, not model training. Switching this off stops future use of aggregate-personalized history, but old replies remain viewable until you delete the conversation. This does not enable guardian alerts.',
                      'اختیاری: مدد کے لیے موڈ، جانچ، تحقیقی خطرے کے اندازے اور جریدے کے مجموعی جذباتی اسکور پڑھے جا سکتے ہیں۔ یہ تشخیص نہیں۔ جریدے کا اصل متن، آڈیو، سرپرست کے پیغامات یا فون اطلاعات شامل نہیں۔ گفتگو تسلسل کے لیے ہے، تربیت کے لیے نہیں۔ اجازت بند کرنے پر ذاتی اسکور والی سابقہ گفتگو آئندہ جواب میں استعمال نہیں ہوگی، مگر حذف کرنے تک پڑھی جا سکے گی۔ اس سے سرپرست کی اطلاعات فعال نہیں ہوتیں۔',
                      'Optional: Hum-Raaz mood, screening scores, research-only risk estimates aur aggregate journal sentiment scores use kar sakta hai. Yeh diagnosis nahi. Raw journal text, audio, guardian messages aur phone notifications shamil nahi. History continuity ke liye hai, training ke liye nahi. Band karnay par personalized history future replies mein use nahi hogi; puranay replies delete karnay tak parhay ja sakte hain. Is se guardian alerts enable nahi hotay.')),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(_t('Not now', 'ابھی نہیں', 'Abhi nahi'))),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(
                            _t('I agree', 'میں متفق ہوں', 'Main razi hoon')))
                  ]));
      if (!mounted || agreed != true) return;
    }
    setState(() {
      _loading = true;
    });
    try {
      final consent = await _service.consent(enabled);
      if (!mounted) return;
      setState(() {
        _status = ChatbotStatus(
            available: _status?.available == true,
            historyEncrypted: _status?.historyEncrypted == true,
            ai: _status?.ai ?? const ChatbotAi(),
            consent: consent);
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = _t(
              'Consent was not updated. Retry.',
              'اجازت تبدیل نہیں ہوئی۔ دوبارہ کوشش کریں۔',
              'Consent update nahi hui. Retry karein.');
        });
      }
    }
  }

  /// Optional Google Gemini replies. Switching on always shows exactly what is
  /// sent to Google. Free-tier access is limited to general questions.
  Future<void> _aiConsent(bool enabled) async {
    final ai = _status?.ai;
    if (ai == null || !ai.available || _sending || _loading || _offline) return;
    if (enabled) {
      final agreed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                  scrollable: true,
                  title: Text(_t(
                      'Use Google Gemini for replies?',
                      'جواب کے لیے گوگل Gemini استعمال کریں؟',
                      'Jawab ke liye Google Gemini use karein?')),
                  content: Text(
                    (ai.freeTier
                            ? _t(
                                'Ask general questions only. Leave out personal information and details about anyone’s health.\n\n',
                                'صرف عمومی سوالات پوچھیں۔ ذاتی معلومات یا کسی کی صحت سے متعلق تفصیلات شامل نہ کریں۔\n\n',
                                'Sirf aam sawal poochhein. Zaati maloomat ya kisi ki sehat ki tafseel shamil na karein.\n\n',
                              )
                            : '') +
                        _t(
                          'Google receives your message and up to 10 recent turns from this conversation. HerCare filters detected phone numbers, email addresses, ID numbers and links. Names, addresses or other details typed into messages may still be sent. Avoid typing identifying details.\n\n'
                              'HerCare excludes your account details, scores, journal files and guardian chat from this request. Messages that HerCare flags for urgent help use HerCare’s own guidance. Replies can be wrong. You can turn Gemini off at any time.',
                          'گوگل کو آپ کا پیغام اور اسی گفتگو کے حالیہ ۱۰ تک پیغامات ملتے ہیں۔ ہرکیئر شناخت کیے گئے فون نمبر، ای میل، شناختی نمبر اور لنک ہٹاتا ہے۔ پیغام میں لکھا نام، پتہ یا دوسری ذاتی تفصیل پھر بھی بھیجی جا سکتی ہے۔ شناختی تفصیل لکھنے سے گریز کریں۔\n\n'
                              'اس درخواست میں اکاؤنٹ کی تفصیل، اسکور، جریدے کی فائل یا سرپرست کی چیٹ شامل نہیں۔ فوری مدد کے لیے شناخت کیے گئے پیغامات پر ہرکیئر اپنی رہنمائی دکھاتا ہے۔ جواب غلط ہو سکتا ہے۔ آپ Gemini کسی وقت بھی بند کر سکتی ہیں۔',
                          'Google ko aap ka paigham aur isi guftagu ke 10 tak haal ke paigham milte hain. HerCare pehchanay gaye phone number, email, ID number aur link hata deta hai. Paigham mein likha naam, pata ya doosri zaati tafseel phir bhi Google ko ja sakti hai. Pehchan wali tafseel na likhein.\n\n'
                              'Account ki tafseel, scores, journal ki files aur guardian chat is request mein shamil nahi. Fori madad wale paigham par HerCare apni rehnumai dikhata hai. Jawab ghalat ho sakta hai. Gemini kabhi bhi band kar sakti hain.',
                        ),
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: Text(_t('Not now', 'ابھی نہیں', 'Abhi nahi'))),
                    FilledButton(
                        key: const ValueKey('gemini-agree'),
                        onPressed: () => Navigator.pop(context, true),
                        child: Text(
                            _t('I agree', 'میں متفق ہوں', 'Main razi hoon')))
                  ]));
      if (!mounted || agreed != true) return;
    }
    setState(() => _loading = true);
    try {
      final updated = await _service.aiConsent(enabled);
      if (!mounted) return;
      setState(() {
        _status = ChatbotStatus(
            available: _status?.available == true,
            historyEncrypted: _status?.historyEncrypted == true,
            consent: _status?.consent ?? const ChatbotConsent(),
            ai: updated);
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = _t(
              'Gemini setting was not updated. Retry.',
              'Gemini کی ترتیب تبدیل نہیں ہوئی۔ دوبارہ کوشش کریں۔',
              'Gemini setting update nahi hui. Retry karein.');
        });
      }
    }
  }

  Future<void> _showReplyLanguage() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text(_t('Reply language', 'جواب کی زبان', 'Reply language')),
        children: [
          for (final (value, label) in [
            (
              'app',
              _t('Follow app language', 'ایپ کی زبان', 'App ki language')
            ),
            ('en', 'English'),
            ('ur', 'اردو'),
            ('roman_ur', 'Roman Urdu'),
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, value),
              child: Text(label,
                  style: (_languageOverride ?? 'app') == value
                      ? const TextStyle(fontWeight: FontWeight.w700)
                      : null),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    setState(() => _languageOverride = choice == 'app' ? null : choice);
  }

  Future<void> _showPrivacy() => showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => StatefulBuilder(
          builder: (sheetContext, redraw) {
            final status = _status;
            final editable =
                status != null && !_loading && !_sending && !_offline;
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        _t('Privacy settings', 'رازداری کی ترتیبات',
                            'Privacy settings'),
                        style: Theme.of(sheetContext).textTheme.titleLarge),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: status?.consent.enabled == true,
                      title: Text(_t(
                          'Use my aggregate scores',
                          'میرے مجموعی اسکور استعمال کریں',
                          'Meray aggregate scores use karein')),
                      subtitle: Text(_t(
                          'Use a summary of your recorded check-ins for replies.',
                          'جواب کے لیے آپ کے اندراجات کا خلاصہ استعمال کریں۔',
                          'Jawab ke liye check-ins ka khulasa use karein.')),
                      onChanged: !editable
                          ? null
                          : (value) async {
                              await _consent(value);
                              if (sheetContext.mounted) redraw(() {});
                            },
                    ),
                    if (status?.ai.available == true) ...[
                      const SizedBox(height: 8),
                      SwitchListTile(
                        key: const ValueKey('gemini-switch'),
                        contentPadding: EdgeInsets.zero,
                        value: status!.ai.enabled,
                        title: Text(_t(
                            'Use Google Gemini for replies',
                            'جواب کے لیے گوگل Gemini استعمال کریں',
                            'Jawab ke liye Google Gemini use karein')),
                        subtitle: Text(status.ai.freeTier
                            ? _t(
                                'General questions only · keep personal details private',
                                'صرف عمومی سوالات · ذاتی تفصیلات شامل نہ کریں',
                                'Sirf aam sawal · zaati tafseel shamil na karein')
                            : _t(
                                'Optional · sends recent chat text to Google',
                                'اختیاری · حالیہ گفتگو گوگل کو بھیجی جاتی ہے',
                                'Optional · haal ki chat Google ko jati hai')),
                        onChanged: !editable
                            ? null
                            : (value) async {
                                await _aiConsent(value);
                                if (sheetContext.mounted) redraw(() {});
                              },
                      ),
                    ],
                    const SizedBox(height: 12),
                    Text(_t(
                        'Online conversations stay on the server until you delete them. Offline conversations stay on this screen.',
                        'آن لائن گفتگو حذف کرنے تک سرور پر رہتی ہے۔ آف لائن گفتگو اسی اسکرین پر رہتی ہے۔',
                        'Online guftagu delete karnay tak server par rehti hai. Offline guftagu isi screen par rehti hai.')),
                  ],
                ),
              ),
            );
          },
        ),
      );

  @override
  void dispose() {
    ++_epoch;
    _cache.clear();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    context.watch<LanguageProvider>();
    final language = _language;
    return Scaffold(
      backgroundColor: context.hcBg,
      appBar: AppBar(
          backgroundColor: context.hcBg,
          centerTitle: false,
          toolbarHeight:
              72 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.8),
          title: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: const BoxDecoration(
                  gradient: AppColors.primaryGradient, shape: BoxShape.circle),
              child: const Icon(Icons.chat_bubble_rounded,
                  color: Colors.white, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_t('Hum-Raaz', 'ہم راز', 'Hum-Raaz'),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                        _t(
                            'Wellbeing support · not a therapist',
                            'صحت کی مدد · معالج نہیں',
                            'Wellbeing support · therapist nahi'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(color: context.hcTextSecondary)),
                  ]),
            ),
          ]),
          actions: [
            PopupMenuButton<String>(
              tooltip:
                  _t('Conversation menu', 'گفتگو کا مینو', 'Conversation menu'),
              onSelected: (action) {
                switch (action) {
                  case 'new':
                    _newConversation(offline: _offline);
                  case 'history':
                    _showHistory();
                  case 'delete':
                    _delete();
                  case 'language':
                    _showReplyLanguage();
                  case 'privacy':
                    _showPrivacy();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'new',
                    enabled: !_sending && !_loading,
                    child: Text(_t('New', 'نئی گفتگو', 'Nayi'))),
                PopupMenuItem(
                    value: 'history',
                    enabled: !_sending && !_offline,
                    child: Text(_t('History', 'تاریخ', 'History'))),
                if (_session != null)
                  PopupMenuItem(
                      value: 'delete',
                      enabled: !_sending && !_loading,
                      child: Text(_t('Delete', 'حذف', 'Delete'))),
                PopupMenuItem(
                    value: 'language',
                    child: Text(_t(
                        'Reply language', 'جواب کی زبان', 'Reply language'))),
                PopupMenuItem(
                    value: 'privacy',
                    child: Text(_t('Privacy settings', 'رازداری کی ترتیبات',
                        'Privacy settings'))),
              ],
            ),
          ]),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
          child: TextButton.icon(
            onPressed: () => context.push(AppRoutes.crisis),
            icon: const Icon(Icons.health_and_safety_outlined,
                color: AppColors.crisis),
            label: Text(_t('Immediate Help', 'فوری مدد', 'Immediate Help')),
          ),
        ),
      ),
      body: SafeArea(
          top: false,
          child: ListView(
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
              children: [
                _notice(_offline
                    ? _t(
                        'Limited offline guide · not live AI · no scores or notifications',
                        'محدود آف لائن رہنمائی · براہ راست AI نہیں · اسکور یا اطلاعات نہیں',
                        'Limited offline guide · live AI nahi · scores ya notifications nahi')
                    : _t(
                        'Server support · research-only, not diagnosis · private history',
                        'سرور کی مدد · تحقیقی، تشخیص نہیں · نجی گفتگو',
                        'Server support · research-only, diagnosis nahi · private history')),
                if (_error != null) _notice(_error!, error: true),
                if (_loading)
                  const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator())),
                if (!_offline && (_error != null || _status?.available != true))
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    OutlinedButton(
                        onPressed: _loading || _sending ? null : _connect,
                        child: Text(_t('Retry connection', 'رابطے کی کوشش',
                            'Connection retry'))),
                    OutlinedButton(
                        onPressed: _loading || _sending
                            ? null
                            : () => _newConversation(offline: true),
                        child: Text(_t('Limited offline support',
                            'محدود آف لائن مدد', 'Limited offline support'))),
                  ]),
                if (_messages.isEmpty && !_loading)
                  Container(
                      margin: const EdgeInsets.symmetric(vertical: 12),
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                          gradient:
                              context.isDark ? null : AppColors.heroGradient,
                          color: context.isDark ? context.hcSurface : null,
                          borderRadius: BorderRadius.circular(24)),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                                _offline
                                    ? OfflineSupport.reply(language)
                                    : _t(
                                        'What would help you today?',
                                        'آج آپ کو کس طرح کی مدد چاہیے؟',
                                        'Aaj aap ko kis tarah ki madad chahiye?'),
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyLarge
                                    ?.copyWith(
                                        color: context.isDark
                                            ? context.hcTextPrimary
                                            : AppColors.textPrimary)),
                            if (!_offline && _status?.available == true) ...[
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final prompt in [
                                    _t(
                                        'I feel overwhelmed',
                                        'میں بہت پریشان ہوں',
                                        'Main bohat pareshan hoon'),
                                    _t(
                                        'Help me ask for support',
                                        'مدد مانگنے میں میری مدد کریں',
                                        'Madad maangnay mein meri madad karein'),
                                    _t(
                                        'Guide me through grounding',
                                        'توجہ کی مختصر مشق بتائیں',
                                        'Grounding ki chhoti mashq batayein'),
                                  ])
                                    ActionChip(
                                      label: Text(prompt),
                                      onPressed: _sending || _pending != null
                                          ? null
                                          : () {
                                              _controller.text = prompt;
                                              _send();
                                            },
                                    ),
                                ],
                              ),
                            ],
                          ])),
                if (_messageCursor != null)
                  TextButton(
                      onPressed: _loading ? null : _older,
                      child: Text(_t('Earlier messages', 'پرانے پیغامات',
                          'Puranay messages'))),
                for (final message in _messages) _bubble(message),
                if (_pending != null && !_sending)
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_t('Pending confirmation', 'تصدیق باقی ہے',
                                    'Confirmation pending')),
                                Text(_pending!.text),
                                Wrap(spacing: 8, children: [
                                  TextButton(
                                      onPressed: _send,
                                      child: Text(_t(
                                          'Retry same message',
                                          'اسی پیغام کی کوشش',
                                          'Same message retry'))),
                                  TextButton(
                                      onPressed: () => setState(() {
                                            _pending = null;
                                            _controller.clear();
                                          }),
                                      child: Text(_t(
                                          'Dismiss pending copy',
                                          'عارضی نقل ہٹائیں',
                                          'Pending copy hata dein')))
                                ]),
                              ]))),
                if (_offline)
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (!_offlineUrgent)
                      OutlinedButton(
                          onPressed: () {
                            setState(() {
                              _messages.add(ChatbotMessage(
                                  id: ChatbotService.requestId(),
                                  role: 'assistant',
                                  content: OfflineSupport.grounding(language),
                                  language: language,
                                  createdAt: DateTime.now(),
                                  metadata: const {'mode': 'offline_support'}));
                            });
                            _scrollEnd();
                          },
                          child: Text(_t('Grounding card', 'توجہ کی مشق',
                              'Grounding card'))),
                    OutlinedButton(
                        onPressed: () {
                          _newConversation();
                          _connect();
                        },
                        child: Text(_t('Reconnect online', 'آن لائن رابطہ',
                            'Online reconnect'))),
                  ]),
                const SizedBox(height: 10),
                Directionality(
                    textDirection: language == 'ur'
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                              child: TextField(
                                  key: const ValueKey('chatbot-composer'),
                                  controller: _controller,
                                  enabled: !_sending &&
                                      _pending == null &&
                                      !_loading &&
                                      (_offline || _status?.available == true),
                                  minLines: 1,
                                  maxLines: 4,
                                  maxLength: 2000,
                                  decoration: InputDecoration(
                                      counterText: '',
                                      hintText: _t('Write a message…',
                                          'پیغام لکھیں…', 'Message likhein…'),
                                      border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(26)),
                                      enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(26),
                                          borderSide: BorderSide(
                                              color: context.hcOutline)),
                                      focusedBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(26),
                                          borderSide: BorderSide(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary,
                                              width: 1.6))))),
                          const SizedBox(width: 8),
                          IconButton.filled(
                              style: IconButton.styleFrom(
                                  minimumSize: const Size(52, 52)),
                              tooltip: _t('Send', 'ارسال', 'Send'),
                              onPressed: _sending ||
                                      _pending != null ||
                                      _loading ||
                                      (!_offline && _status?.available != true)
                                  ? null
                                  : _send,
                              icon: _sending
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2))
                                  : const Icon(Icons.send)),
                        ])),
              ])),
    );
  }

  Widget _notice(String text, {bool error = false}) {
    final color = error ? AppColors.error : AppColors.primary;
    return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
            color: context.isDark
                ? color.withValues(alpha: 0.16)
                : (error
                    ? AppColors.errorContainer
                    : AppColors.primaryContainer),
            borderRadius: BorderRadius.circular(16)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(error ? Icons.error_outline_rounded : Icons.lock_outline_rounded,
              size: 16, color: context.isDark ? AppColors.primaryLight : color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: context.isDark ? AppColors.primaryLight : color,
                    fontWeight: FontWeight.w600)),
          ),
        ]));
  }

  String _modeLabel(String mode) => switch (mode) {
        'offline_support' => _t('Fixed offline guide', 'مقررہ آف لائن رہنمائی',
            'Fixed offline guide'),
        'gemini' => _t(
            'Google Gemini reply · can be wrong',
            'گوگل Gemini کا جواب · غلط ہو سکتا ہے',
            'Google Gemini ka jawab · ghalat ho sakta hai'),
        'retrieval_only' || 'local_rag' || 'grounded_support' => _t(
            'From HerCare’s reviewed guide',
            'ہرکیئر کی جائزہ شدہ رہنمائی سے',
            'HerCare ki reviewed guide se'),
        'safety' =>
          _t('Safety guidance', 'حفاظتی رہنمائی', 'Hifazati rehnumai'),
        'unavailable' => _t('Limited reply', 'محدود جواب', 'Limited jawab'),
        _ => _t('HerCare guidance', 'ہرکیئر کی رہنمائی', 'HerCare ki rehnumai'),
      };

  Widget _bubble(ChatbotMessage message) => Directionality(
      textDirection:
          message.language == 'ur' ? TextDirection.rtl : TextDirection.ltr,
      child: Align(
          alignment: message.isUser
              ? AlignmentDirectional.centerEnd
              : AlignmentDirectional.centerStart,
          child: Container(
              width: double.infinity,
              margin: EdgeInsetsDirectional.only(
                  start: message.isUser ? 40 : 0,
                  end: message.isUser ? 0 : 40,
                  bottom: 12),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
              decoration: BoxDecoration(
                  gradient: message.isUser ? AppColors.primaryGradient : null,
                  color: message.isUser ? null : context.hcSurface,
                  borderRadius: BorderRadiusDirectional.only(
                    topStart: const Radius.circular(20),
                    topEnd: const Radius.circular(20),
                    bottomStart: Radius.circular(message.isUser ? 20 : 6),
                    bottomEnd: Radius.circular(message.isUser ? 6 : 20),
                  ),
                  boxShadow: message.isUser ? null : context.hcSoftShadow,
                  border: message.isUser || !context.isDark
                      ? null
                      : Border.all(color: context.hcOutline)),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        message.isUser
                            ? _t('You', 'آپ', 'Aap')
                            : _t('Hum-Raaz', 'ہم راز', 'Hum-Raaz'),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: message.isUser
                                ? Colors.white.withValues(alpha: 0.85)
                                : Theme.of(context).colorScheme.primary)),
                    const SizedBox(height: 4),
                    SelectableText(message.content,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: message.isUser
                                ? Colors.white
                                : context.hcTextPrimary)),
                    if (!message.isUser && message.metadata['mode'] is String)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(_modeLabel(message.metadata['mode']),
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: context.hcTextSecondary)),
                      ),
                    if (!message.isUser) ..._sources(message.metadata),
                    if (!message.isUser) ..._actions(message.metadata),
                  ]))));

  List<Widget> _sources(Map<String, dynamic> metadata) {
    final sources = metadata['sources'];
    if (sources is! List) return [];
    return sources
        .whereType<Map>()
        .take(5)
        .map((source) => Padding(
            padding: const EdgeInsets.only(top: 8),
            child: SelectableText(
                '${source['title'] ?? source['id'] ?? 'Source'}${source['url'] is String ? '\n${source['url']}' : ''}',
                style: Theme.of(context).textTheme.bodySmall)))
        .toList();
  }

  List<Widget> _actions(Map<String, dynamic> metadata) {
    final actions = metadata['actions'];
    if (actions is! List) return [];
    const routes = {
      'tests': AppRoutes.tests,
      'mood': AppRoutes.mood,
      'journal': AppRoutes.journal,
      'breathing': AppRoutes.breathing,
      'grounding': '${AppRoutes.cbtExercise}?id=grounding_54321',
      'guardian': AppRoutes.guardianLink,
      'crisis': AppRoutes.crisis
    };
    final widgets = <Widget>[];
    for (final action in actions.take(4)) {
      final id = action is String
          ? action
          : action is Map
              ? action['id']
              : null;
      final route = routes[id];
      if (route == null) continue;
      widgets.add(TextButton(
          onPressed: () => context.push(route),
          child: Text(action is Map && action['label'] is String
              ? action['label'] as String
              : '$id')));
    }
    return widgets;
  }
}

class _PendingSend {
  const _PendingSend(this.text, this.language, this.id);
  final String text, language, id;
}
