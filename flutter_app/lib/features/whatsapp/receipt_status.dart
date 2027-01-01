import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'whatsapp_service.dart';

class WhatsappReceiptStatus extends ConsumerStatefulWidget {
  const WhatsappReceiptStatus({super.key, required this.billId});
  final String billId;
  @override
  ConsumerState<WhatsappReceiptStatus> createState() =>
      _WhatsappReceiptStatusState();
}

class _WhatsappReceiptStatusState extends ConsumerState<WhatsappReceiptStatus> {
  Map<String, dynamic>? _message;
  String? _error;
  bool _loading = true;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!ref.read(whatsappEnabledProvider)) return;
    setState(() => _loading = true);
    try {
      final result = await ref
          .read(whatsappApiProvider)
          .call('receiptStatus', {'billId': widget.billId});
      if (mounted) {
        setState(() {
          _message = (result['message'] as Map?)?.cast<String, dynamic>();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is WhatsappException
            ? e.message
            : 'Receipt status is unavailable.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => !ref.watch(whatsappEnabledProvider)
      ? const SizedBox.shrink()
      : Card(
          child: ListTile(
        leading: const Icon(Icons.chat_outlined),
        title: const Text('WhatsApp receipt'),
        subtitle: Text(_loading
            ? 'Checking status…'
            : _error ??
                (_message == null
                    ? 'No message is queued. Bills are sent after the invoice syncs and its payment is confirmed, when messaging is enabled.'
                    : '${whatsappStateLabel(_message!['state'] as String)}${_message!['reason'] != null ? '\n${_message!['reason']}' : ''}'
                        '${whatsappRatingLabel(_message!['rating']) != null ? '\nCustomer rating: ${whatsappRatingLabel(_message!['rating'])}' : ''}'
                        '${_message!['comment'] != null ? '\n“${_message!['comment']}”' : ''}')),
        trailing: IconButton(
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh receipt status'),
      ));
}
