import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/state.dart';
import 'whatsapp_service.dart';

class WhatsappScreen extends ConsumerStatefulWidget {
  const WhatsappScreen({super.key});
  @override
  ConsumerState<WhatsappScreen> createState() => _WhatsappScreenState();
}

class _WhatsappScreenState extends ConsumerState<WhatsappScreen> {
  Map<String, dynamic>? _overview;
  List<Map<String, dynamic>> _contacts = [], _templates = [];
  final _selected = <String>{};
  final _values = <TextEditingController>[];
  final _image = TextEditingController();
  String? _next, _error, _notice, _receiptTemplate, _offerTemplate;
  bool _enabled = false, _receipts = false, _busy = true, _loadingMore = false;
  Uint8List? _offerImage;
  String? _offerImageName;

  Future<void> _pickImage() async {
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (file == null) return;
      if (await file.length() > 5 * 1024 * 1024) {
        _say('Choose an image up to 5 MB.');
        return;
      }
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(() {
          _offerImage = bytes;
          _offerImageName = file.name;
          _image.clear();
        });
      }
    } catch (_) {
      _say(
          'Could not open the image. Please choose a JPEG or PNG image again.');
    }
  }

  List<Map<String, dynamic>> _maps(dynamic value) => (value as List? ?? [])
      .map((e) => (e as Map).cast<String, dynamic>())
      .toList();
  String _key(Map<String, dynamic> t) => '${t['name']}|${t['language']}';
  WhatsappApi get _api => ref.read(whatsappApiProvider);
  bool _eligible(Map<String, dynamic> c) =>
      c['marketing'] == true && c['blocked'] != true;
  void _say(String s) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _values) {
      c.dispose();
    }
    _image.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (ref.read(roleProvider) != AppRole.owner ||
        !ref.read(whatsappEnabledProvider)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final overview = await _api.call('overview');
      final contacts = await _api.call('contacts');
      final response = overview['connected'] == true
          ? await _api.call('templates')
          : <String, dynamic>{};
      if (!mounted) return;
      final config = (overview['settings'] as Map).cast<String, dynamic>();
      final templates = _maps(response['templates']);
      final receipt =
          '${config['receiptTemplate']}|${config['receiptLanguage']}';
      setState(() {
        _overview = overview;
        _contacts = _maps(contacts['contacts']);
        _next = contacts['next'] as String?;
        _templates = templates;
        _enabled = config['enabled'] == true;
        _receipts = config['autoReceipts'] == true;
        _receiptTemplate =
            templates.any((t) => _key(t) == receipt) ? receipt : null;
        _selected.removeWhere(
            (p) => !_contacts.any((c) => c['phone'] == p && _eligible(c)));
        _offerTemplate = null;
        for (final c in _values) {
          c.dispose();
        }
        _values.clear();
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is WhatsappException
            ? e.message
            : 'Could not load WhatsApp. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connect() async {
    final connected = await showDialog<bool>(
        context: context,
        builder: (_) => _ConnectionDialog(
            api: _api, phone: _overview?['phone'] as String? ?? ''));
    if (connected == true) await _load();
  }

  Future<void> _more() async {
    if (_next == null || _loadingMore) return;
    setState(() => _loadingMore = true);
    try {
      final page = await _api.call('contacts', {'after': _next});
      if (mounted) {
        setState(() {
          _contacts.addAll(_maps(page['contacts']));
          _next = page['next'] as String?;
        });
      }
    } catch (e) {
      _say(e.toString());
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final t = _templates.where((t) => _key(t) == _receiptTemplate).firstOrNull;
    try {
      await _api.call('saveSettings', {
        'enabled': _enabled,
        'autoReceipts': _receipts,
        'receiptTemplate': t?['name'] ?? '',
        'receiptLanguage': t?['language'] ?? ''
      });
      _say('WhatsApp settings saved.');
      await _load();
    } catch (e) {
      _say(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _chooseOffer(String? value) {
    final t = _templates.where((t) => _key(t) == value).firstOrNull;
    setState(() {
      _offerTemplate = value;
      for (final c in _values) {
        c.dispose();
      }
      _values.clear();
      for (var i = 0; i < (t?['variables'] as int? ?? 0); i++) {
        _values.add(TextEditingController());
      }
    });
  }

  Future<void> _preview() async {
    final t = _templates.where((t) => _key(t) == _offerTemplate).firstOrNull;
    if (t == null) {
      _say('Choose an approved offer template.');
      return;
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final preview = await _api.call('previewCampaign', {
        'phones': _selected.toList(),
        'templateName': t['name'],
        'language': t['language'],
        'values': _values.map((c) => c.text.trim()).toList(),
        'imageUrl': _image.text.trim(),
        if (_offerImage != null && t['header'] == 'IMAGE')
          'imageBase64': base64Encode(_offerImage!),
      });
      if (!mounted) return;
      final send = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  title: Text('Send offer to ${preview['count']} customers?'),
                  content: SingleChildScrollView(
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(preview['preview'] as String),
                        if (t['header'] == 'IMAGE' && _offerImage != null)
                          Image.memory(_offerImage!,
                              height: 160, fit: BoxFit.contain),
                        if (t['header'] == 'IMAGE' && _offerImage == null)
                          Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child:
                                  Text('Offer image\n${_image.text.trim()}')),
                        const SizedBox(height: 16),
                        if ((preview['excluded'] as int? ?? 0) > 0)
                          Text(
                              '${preview['excluded']} contacts excluded by their current preference.'),
                        const Text(
                            'Meta messaging charges apply. Customers can reply STOP to stop messages.')
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text('Send ${preview['count']} messages'))
                  ]));
      if (send != true) return;
      final result =
          await _api.call('sendCampaign', {'campaignId': preview['id']});
      if (!mounted) return;
      setState(() {
        _selected.clear();
        _notice =
            '${result['count']} messages queued. Refresh to see delivery updates.';
      });
      await _load();
    } catch (e) {
      _say(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stop(Map<String, dynamic> c) async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Stop messages for this customer?'),
                content: Text(
                    '${c['name']}\n+${c['phone']}\n\nFuture messages will be suppressed until the customer gives fresh permission.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Stop messages'))
                ]));
    if (yes != true) return;
    try {
      await _api.call(
          'setContactPreference', {'phone': c['phone'], 'preference': 'stop'});
      await _load();
    } catch (e) {
      _say(e.toString());
    }
  }

  Widget _templatePicker({required bool receipt}) => DropdownButtonFormField<
          String>(
      key: ValueKey(
          '${receipt ? 'receipt' : 'offer'}_${receipt ? _receiptTemplate : _offerTemplate}'),
      value: receipt ? _receiptTemplate : _offerTemplate,
      isExpanded: true,
      decoration: InputDecoration(
          labelText: receipt
              ? 'Approved receipt template'
              : 'Approved offer template'),
      items: _templates
          .where((t) => t['category'] == (receipt ? 'UTILITY' : 'MARKETING'))
          .map((t) => DropdownMenuItem(
              value: _key(t),
              child: Text('${t['name']} · ${t['language']}',
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: _busy
          ? null
          : receipt
              ? (v) => setState(() => _receiptTemplate = v)
              : _chooseOffer);

  @override
  Widget build(BuildContext context) {
    if (ref.watch(roleProvider) != AppRole.owner) {
      return const Center(child: Text('Only the owner can manage WhatsApp.'));
    }
    if (!ref.watch(whatsappEnabledProvider)) {
      return Scaffold(
        appBar: AppBar(title: const Text('WhatsApp')),
        body: const Center(child: Text('WhatsApp is not enabled in this version.')),
      );
    }
    final theme = Theme.of(context);
    final connected = _overview?['connected'] == true;
    final offer =
        _templates.where((t) => _key(t) == _offerTemplate).firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('WhatsApp'), actions: [
        IconButton(
            onPressed: _busy ? null : _load,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh messaging status')
      ]),
      body: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 880),
              child: ListView(padding: const EdgeInsets.all(20), children: [
                if (_busy) const LinearProgressIndicator(),
                if (_error != null)
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Connect WhatsApp',
                                    style: theme.textTheme.titleLarge),
                                const SizedBox(height: 10),
                                Text(_error!),
                                const SizedBox(height: 12),
                                const Text(
                                    'Automatic messaging needs the studio’s WhatsApp Business Platform number, approved templates and the secure messaging backend. Firebase Functions requires the Blaze plan. Meta messaging charges apply.'),
                                TextButton.icon(
                                    onPressed: _busy ? null : _connect,
                                    icon: const Icon(Icons.link),
                                    label: const Text(
                                        'Update business connection')),
                              ]))),
                if (_overview != null) ...[
                  Card(
                      child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                    connected
                                        ? 'Business number connected'
                                        : 'Connect this studio’s business number',
                                    style: theme.textTheme.titleMedium),
                                if (connected) Text('+${_overview!['phone']}'),
                                TextButton.icon(
                                    onPressed: _busy ? null : _connect,
                                    icon: const Icon(Icons.link),
                                    label: Text(connected
                                        ? 'Update business connection'
                                        : 'Connect business number')),
                                SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text('WhatsApp sending'),
                                    value: _enabled,
                                    subtitle: const Text(
                                        'Applies to new receipts and queued offer messages.'),
                                    onChanged: connected && !_busy
                                        ? (v) => setState(() => _enabled = v)
                                        : null),
                                SwitchListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: const Text(
                                        'Automatic bill and thank-you'),
                                    value: _receipts,
                                    subtitle: const Text(
                                        'One PDF receipt message after a bill syncs, when the customer requested it.'),
                                    onChanged: connected && !_busy
                                        ? (v) => setState(() => _receipts = v)
                                        : null),
                                _templatePicker(receipt: true),
                                const SizedBox(height: 12),
                                FilledButton(
                                    onPressed:
                                        connected && !_busy ? _save : null,
                                    child:
                                        const Text('Save messaging settings'))
                              ]))),
                  const SizedBox(height: 18),
                  Text('Customers', style: theme.textTheme.titleLarge),
                  const Text(
                      'Customers appear after a new bill syncs with a WhatsApp choice. Select customers who agreed to offers.'),
                  if (_contacts.isEmpty)
                    const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('No WhatsApp preferences recorded yet.')),
                  for (final c in _contacts)
                    CheckboxListTile(
                        value: _selected.contains(c['phone']),
                        onChanged: !_busy && _eligible(c)
                            ? (v) => setState(() {
                                  if (v == true && _selected.length < 100) {
                                    _selected.add(c['phone'] as String);
                                  } else {
                                    _selected.remove(c['phone']);
                                  }
                                })
                            : null,
                        title:
                            Text('${c['name'] ?? 'Customer'} · +${c['phone']}'),
                        subtitle: Text(c['blocked'] == true
                            ? 'Stopped messages'
                            : _eligible(c)
                                ? 'Agreed to offers'
                                : 'No offer permission'),
                        secondary: PopupMenuButton<String>(
                            tooltip: 'Messaging preference',
                            onSelected: (_) => _stop(c),
                            itemBuilder: (_) => [
                                  const PopupMenuItem(
                                      value: 'stop',
                                      child: Text('Stop messages'))
                                ])),
                  if (_next != null)
                    TextButton(
                        onPressed: _loadingMore ? null : _more,
                        child: Text(
                            _loadingMore ? 'Loading…' : 'Load more customers')),
                  const SizedBox(height: 18),
                  Text('Send an offer', style: theme.textTheme.titleLarge),
                  Text(
                      '${_selected.length} customers selected · up to 100 per campaign'),
                  const SizedBox(height: 12),
                  _templatePicker(receipt: false),
                  if (offer != null)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(offer['text'] as String)),
                  for (var i = 0; i < _values.length; i++)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextField(
                            controller: _values[i],
                            maxLength: 500,
                            decoration: InputDecoration(
                                labelText: 'Template field ${i + 1}'))),
                  if (offer?['header'] == 'IMAGE')
                    OutlinedButton.icon(
                        onPressed: _busy ? null : _pickImage,
                        icon: const Icon(Icons.image_outlined),
                        label: Text(_offerImageName ?? 'Choose offer image')),
                  if (offer?['header'] == 'IMAGE' && _offerImage == null)
                    TextField(
                        controller: _image,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(
                            labelText: 'Offer image URL',
                            helperText:
                                'Public HTTPS link to your offer image')),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                      onPressed: connected &&
                              _enabled &&
                              !_busy &&
                              _selected.isNotEmpty
                          ? _preview
                          : null,
                      icon: const Icon(Icons.preview_outlined),
                      label: const Text('Preview campaign')),
                  if (_notice != null)
                    Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_notice!)),
                  const SizedBox(height: 22),
                  Text('Recent campaigns', style: theme.textTheme.titleLarge),
                  for (final c in _maps(_overview!['campaigns']))
                    if (c['state'] != 'DRAFT')
                      ListTile(
                          title: Text(
                              '${c['templateName']} · ${c['count']} customers'),
                          subtitle: Text(c['state'] as String),
                          trailing: c['state'] == 'QUEUED'
                              ? TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () async {
                                          try {
                                            await _api.call('cancelCampaign',
                                                {'campaignId': c['id']});
                                            await _load();
                                          } catch (e) {
                                            _say(e.toString());
                                          }
                                        },
                                  child: const Text('Cancel remaining'))
                              : null),
                  const SizedBox(height: 18),
                  Text('Recent messages', style: theme.textTheme.titleLarge),
                  const Text(
                      'Accepted means WhatsApp accepted the request. Delivered and read depend on updates from WhatsApp.'),
                  for (final m in _maps(_overview!['messages']))
                    ListTile(
                        leading: Icon(m['kind'] == 'receipt'
                            ? Icons.receipt_long_outlined
                            : Icons.campaign_outlined),
                        title: Text(
                            '${m['invoiceNumber'] ?? 'Offer'} · +${m['phone']}'),
                        subtitle: Text(
                            '${whatsappStateLabel(m['state'] as String)}${m['reason'] != null ? '\n${m['reason']}' : ''}')),
                ],
              ]))),
    );
  }
}

class _ConnectionDialog extends StatefulWidget {
  const _ConnectionDialog({required this.api, required this.phone});
  final WhatsappApi api;
  final String phone;
  @override
  State<_ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<_ConnectionDialog> {
  late final _phone = TextEditingController(
      text: widget.phone.isEmpty ? '' : '+${widget.phone}');
  final _phoneId = TextEditingController(),
      _accountId = TextEditingController(),
      _token = TextEditingController();
  bool _busy = false;
  String? _error;
  @override
  void dispose() {
    _phone.dispose();
    _phoneId.dispose();
    _accountId.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.call('connectNumber', {
        'phone': _phone.text.trim(),
        'phoneNumberId': _phoneId.text.trim(),
        'businessAccountId': _accountId.text.trim(),
        'accessToken': _token.text.trim()
      });
      _token.clear();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Connect this studio’s WhatsApp'),
        content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text(
                  'Use the studio’s number registered with the WhatsApp Business Platform. The account must grant access to the StudioFlow Meta app. Phone app use alone does not provide API access.'),
              const SizedBox(height: 16),
              TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                      labelText: 'Business number with country code')),
              TextField(
                  controller: _phoneId,
                  decoration:
                      const InputDecoration(labelText: 'Meta phone number ID')),
              TextField(
                  controller: _accountId,
                  decoration: const InputDecoration(
                      labelText: 'WhatsApp Business account ID')),
              TextField(
                  controller: _token,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(
                      labelText: 'Business access token',
                      helperText:
                          'Encrypted on the server. Saved tokens are never shown here.')),
              const SizedBox(height: 12),
              const Text(
                  'The number is verified with Meta. Messaging starts paused after connecting.'),
              if (_error != null)
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error))
            ]))),
        actions: [
          TextButton(
              onPressed: _busy ? null : () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: _busy ? null : _connect,
              child: Text(_busy ? 'Connecting…' : 'Verify and connect'))
        ],
      );
}
