import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'passenger_app_settings.dart';

class PassengerChatPage extends StatefulWidget {
  const PassengerChatPage({super.key, required this.orderId});
  final String orderId;

  @override
  State<PassengerChatPage> createState() => _PassengerChatPageState();
}

class _PassengerChatPageState extends State<PassengerChatPage> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  late final Stream<List<Map<String, dynamic>>> _messages;
  bool _sending = false;
  String? _sendError;

  @override
  void initState() {
    super.initState();
    _messages = Supabase.instance.client
        .from('taxi_order_messages')
        .stream(primaryKey: ['id'])
        .eq('order_id', widget.orderId)
        .order('created_at', ascending: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _sendQuickPhrase(String phrase) async {
    if (_sending) return;
    _controller.text = phrase;
    await _send();
  }

  Future<void> _send() async {
    final body = _controller.text.trim();
    if (body.isEmpty || _sending) return;
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) {
      setState(() => _sendError = passengerText(
            context,
            'Нет активной сессии. Перезапустите приложение и повторите.',
            'Белсенді сессия жоқ. Қолданбаны қайта іске қосып көріңіз.',
          ));
      return;
    }
    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      await Supabase.instance.client.from('taxi_order_messages').insert({
        'order_id': widget.orderId,
        'sender_id': userId,
        'body': body,
      });
      _controller.clear();
      if (_scrollController.hasClients) {
        await _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    } on PostgrestException catch (error) {
      if (mounted) setState(() => _sendError = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _sendError = passengerText(
              context,
              'Не удалось отправить сообщение',
              'Хабарламаны жіберу мүмкін болмады',
            ));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _timeLabel(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '';
    return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final userId = Supabase.instance.client.auth.currentUser?.id;
    final quickPhrases = <String>[
      passengerText(context, 'Я на месте', 'Мен келдім'),
      passengerText(context, 'Подъедьте, пожалуйста', 'Өтінемін, жақындаңыз'),
      passengerText(context, 'Не вижу вашу машину', 'Көлігіңізді көрмей тұрмын'),
      passengerText(context, 'Буду через 2 минуты', '2 минутта жетемін'),
    ];
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FA),
      appBar: AppBar(
        title: Text(passengerText(context, 'Чат с водителем', 'Жүргізушімен чат')),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF172B3A),
        elevation: 0,
      ),
      body: Column(
        children: [
          Expanded(
            child: StreamBuilder<List<Map<String, dynamic>>>(
              stream: _messages,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Text(passengerText(
                      context,
                      'Не удалось загрузить сообщения',
                      'Хабарламаларды жүктеу мүмкін болмады',
                    )),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final messages = snapshot.data!;
                if (messages.isEmpty) {
                  return Center(
                    child: Text(passengerText(
                      context,
                      'Напишите водителю — сообщения появятся здесь',
                      'Жүргізушіге жазыңыз — хабарламалар осында көрінеді',
                    )),
                  );
                }
                final ordered = messages.reversed.toList(growable: false);
                return ListView.builder(
                  controller: _scrollController,
                  reverse: true,
                  padding: const EdgeInsets.fromLTRB(12, 14, 12, 14),
                  itemCount: ordered.length,
                  itemBuilder: (context, index) {
                    final message = ordered[index];
                    final mine = message['sender_id'] == userId;
                    return Align(
                      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        constraints: BoxConstraints(
                          maxWidth: MediaQuery.of(context).size.width * .78,
                        ),
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.fromLTRB(13, 9, 13, 7),
                        decoration: BoxDecoration(
                          color: mine ? const Color(0xFFE6F1FF) : Colors.white,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                message['body']?.toString() ?? '',
                                style: const TextStyle(
                                  fontSize: 15,
                                  color: Color(0xFF172B3A),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _timeLabel(message['created_at']),
                              style: const TextStyle(
                                fontSize: 10,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          if (_sendError != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Text(
                _sendError!,
                style: const TextStyle(color: Colors.red, fontSize: 12),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    passengerText(context, 'Быстрые фразы', 'Дайын хабарламалар'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF64748B),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    children: quickPhrases
                        .map((phrase) => ActionChip(
                              label: Text(phrase),
                              visualDensity: VisualDensity.compact,
                              onPressed: _sending
                                  ? null
                                  : () => _sendQuickPhrase(phrase),
                            ))
                        .toList(growable: false),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          minLines: 1,
                          maxLines: 4,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            hintText: passengerText(
                              context,
                              'Сообщение водителю',
                              'Жүргізушіге хабарлама',
                            ),
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                          ),
                          onSubmitted: (_) => _send(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filled(
                        onPressed: _sending ? null : _send,
                        icon: _sending
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.send_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
