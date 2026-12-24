import 'routes.dart';
import '../core/words.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/engine.dart';
import '../core/store.dart';
import 'style.dart';
import 'booking_recovery_dialog.dart';
import 'booking_history_panel.dart';

Future<bool?> showAuth(BuildContext context, TrailStore store) =>
    showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _AuthDialog(store));

class _AuthDialog extends StatefulWidget {
  const _AuthDialog(this.store);
  final TrailStore store;
  @override
  State<_AuthDialog> createState() => _AuthDialogState();
}

class _AuthDialogState extends State<_AuthDialog> {
  final input = TextEditingController();
  late final AppLifecycleListener lifecycle;
  String? issued;
  bool visible = true;
  bool waiting = false;
  bool copied = false;
  String? error;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (mounted) setState(() => visible = state == AppLifecycleState.resumed);
      },
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    input.dispose();
    issued = null;
    super.dispose();
  }

  Future<void> create() async {
    if (waiting || issued != null || input.text.isNotEmpty) return;
    setState(() {
      waiting = true;
      error = null;
    });
    final key = await widget.store.createKey();
    if (!mounted) return;
    setState(() {
      waiting = false;
      issued = key;
      if (key == null) error = widget.store.error ?? 'networkError';
    });
  }

  Future<void> copy() async {
    final key = issued;
    if (waiting || key == null || !visible) return;
    try {
      await Clipboard.setData(ClipboardData(text: key));
      if (mounted) {
        setState(() {
          copied = true;
          error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = 'copyFailed');
    }
  }

  Future<void> submit() async {
    if (waiting || !visible) return;
    setState(() {
      waiting = true;
      error = null;
    });
    final accepted = await widget.store.verifyKey(issued ?? input.text);
    if (!mounted) return;
    if (accepted) {
      issued = null;
      input.clear();
      Navigator.pop(context, true);
    } else {
      setState(() {
        waiting = false;
        error = widget.store.error ?? 'networkError';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.store.t;
    final key = issued;
    return PopScope(
      canPop: !waiting,
      child: AlertDialog(
        scrollable: true,
        title: Text(t('accessKey')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (key == null) ...[
              Text(t('keyHelp')),
              const SizedBox(height: 14),
              TextField(
                key: const Key('login-key'),
                controller: input,
                keyboardType: TextInputType.visiblePassword,
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                enableIMEPersonalizedLearning: false,
                smartDashesType: SmartDashesType.disabled,
                smartQuotesType: SmartQuotesType.disabled,
                autofillHints: null,
                enabled: !waiting,
                onChanged: (_) => setState(() => error = null),
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(labelText: t('accessKey'),hintText: 'BT-…'),
              ),
              const SizedBox(height: 10),
              if (input.text.isEmpty)
                OutlinedButton(
                  key: const Key('login-create'),
                  onPressed: waiting ? null : create,
                  child: Text(t('createKey')),
                ),
            ] else ...[
              Text(t('saveKey')),
              const SizedBox(height: 14),
              Text(
                visible ? key : '••••••••',
                key: const Key('issued-key'),
                style: const TextStyle(fontFamily:'monospace', color:sand, fontSize:15),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const Key('login-copy'),
                onPressed: waiting || !visible ? null : copy,
                icon: Icon(copied ? Icons.check : Icons.copy),
                label: Text(t(copied ? 'keyCopied' : 'copyKey')),
              ),
            ],
            if (waiting) const LinearProgressIndicator(),
            if (error != null)
              Text(t(error!), style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: waiting ? null : () => Navigator.pop(context),
            child: Text(t('close')),
          ),
          FilledButton(
            key: const Key('login-submit'),
            onPressed: waiting || !visible || (key == null && input.text.isEmpty) ? null : submit,
            child: Text(t(key == null ? 'enterKey' : 'savedKeyLogin')),
          ),
        ],
      ),
    );
  }
}

class ProfileView extends StatelessWidget {
  const ProfileView({super.key, required this.store});
  final TrailStore store;
  @override
  Widget build(BuildContext context) {
    final t = store.t;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        SectionTitle(t('profile')),
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const CircleAvatar(
                  backgroundColor: edge,
                  child: Icon(Icons.person_outline, color: sand),
                ),
                const SizedBox(height: 12),
                if (store.demo)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(t('demo'), style: const TextStyle(color: sand)),
                  ),
                Text(store.user == null ? t('profileHint') : t('signedIn')),
                if (store.error != null)
                  Text(t(store.error!), style: TextStyle(color: Theme.of(context).colorScheme.error)),
                const SizedBox(height: 12),
                if (store.user == null)
                  FilledButton(
                    onPressed: () => showAuth(context, store),
                    child: Text(t('login')),
                  )
                else
                  OutlinedButton(
                    onPressed: store.busy
                        ? null
                        : () async {
                            if (!await store.logout() && context.mounted) {
                              notice(context, t(store.error ?? 'error'));
                            }
                          },
                    child: Text(t('logout')),
                  ),
                if (store.user != null && !store.demo)
                  TextButton(
                    onPressed: store.busy ? null : () async {
                      final agreed = await showDialog<bool>(
                        context: context,
                        builder: (dialog) => AlertDialog(
                          title: Text(t('logoutAllPrompt')),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t('close'))),
                            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(t('logoutAll'))),
                          ],
                        ),
                      );
                      if (agreed != true || !context.mounted) return;
                      if (!await store.logout(all: true) && context.mounted) {
                        notice(context, t(store.error ?? 'error'));
                      }
                    },
                    child: Text(t('logoutAll')),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (store.user != null &&
            !store.admin &&
            store.settings['market'] == true) ...[
          SectionTitle(t('owned')),
          const SizedBox(height: 8),
          for (final car in store.list('owned'))
            Card(
              child: ListTile(
                title: Text(car['model']),
                subtitle: Text(
                  t(car['active'] == true ? 'active' : 'inactive'),
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _showCarEditor(context, store, car),
              ),
            ),
          Text(t('review'), style: const TextStyle(color: muted)),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: () => _showCarEditor(context, store, null),
            icon: const Icon(Icons.add),
            label: Text(t('listCar')),
          ),
        ],
      ],
    );
  }
}

class OrdersView extends StatelessWidget {
  const OrdersView({super.key, required this.store, this.admin = false});
  final TrailStore store;
  final bool admin;

  @override
  Widget build(BuildContext context) {
    final t = store.t;
    final orders = admin
        ? store.orders
        : store.orders
              .where(
                (o) =>
                    o['user'] == store.user?['id'] ||
                    o['owner'] == store.user?['id'],
              )
              .toList();
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        SectionTitle(t('orders')),
        const SizedBox(height: 12),
        if (store.user == null) ...[
          Text(t('profileHint')),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: () => showAuth(context, store),
            child: Text(t('login')),
          ),
        ] else if (orders.isEmpty && store.bookingHistorySession == null)
          Text(t('empty'), style: const TextStyle(color: muted)),
        if (store.quotedRecoveryAvailable) ...[
          const SizedBox(height: 10),
          OutlinedButton(
            key: const Key('open-booking-recovery'),
            onPressed: store.busy ? null : () => showBookingRecovery(context, store),
            child: Text(t('quoteRecoveryOpen')),
          ),
        ],
        BookingHistoryPanel(store: store),
        for (final order in orders.reversed)
          _OrderTile(store: store, order: order, admin: admin),
      ],
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({
    required this.store,
    required this.order,
    required this.admin,
  });
  final TrailStore store;
  final Json order;
  final bool admin;

  Future<void> update(BuildContext context, String status) async {
    if (status == 'cancelled') {
      final agreed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(store.t('cancelPrompt')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(store.t('close')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(store.t('confirm')),
            ),
          ],
        ),
      );
      if (agreed != true || !context.mounted) return;
    }
    final ok = await store.mutate('status', {
      'id': order['id'],
      'status': status,
    });
    if (context.mounted) {
      notice(context, store.t(ok ? 'saved' : store.error ?? 'error'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = store.t;
    final status = order['status'] as String;
    final manageable = admin || order['user'] == store.user?['id'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t(status),
              style: const TextStyle(color: sand, fontWeight: FontWeight.w800),
            ),
            Text(
              order['model'],
              style: const TextStyle(fontFamily: 'Oswald', fontSize: 22),
            ),
            Text('${order['start']}  →  ${order['end']}'),
            Text(
              '${t(order['mode'])} · ${store.money(order['total'], order['usdRate'])}',
            ),
            for (final extra in (order['extras'] as List? ?? []))
              Text('${extra['names']?[store.language] ?? t(extra['id'])} · ${store.money(extra['total'], order['usdRate'])}'),
            if (admin) Text(order['email']),
            if ((order['commission'] as int) > 0 && (admin || !manageable))
              Text(
                '${t('commission')} · ${store.money(order['commission'], order['usdRate'])}',
              ),
            if (manageable)
              Wrap(
                spacing: 8,
                children: [
                  if (status == 'pending' || (admin && status == 'confirmed'))
                    TextButton(
                      onPressed: store.busy
                          ? null
                          : () => update(context, 'cancelled'),
                      child: Text(t('cancel')),
                    ),
                  if (admin && status == 'pending')
                    TextButton(
                      onPressed: store.busy
                          ? null
                          : () => update(context, 'confirmed'),
                      child: Text(t('confirm')),
                    ),
                  if (admin && status == 'confirmed')
                    TextButton(
                      onPressed: store.busy
                          ? null
                          : () => update(context, 'completed'),
                      child: Text(t('complete')),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class AdminView extends StatelessWidget {
  const AdminView({super.key, required this.store});
  final TrailStore store;
  @override
  Widget build(BuildContext context) {
    final t = store.t;
    return DefaultTabController(
      length: 5,
      child: Column(
        children: [
          TabBar(
            isScrollable: true,
            tabs: [
              Tab(text: t('fleet')),
              Tab(text: t('orders')),
              Tab(text: t('settings')),
              Tab(text: t('extras')),
              Tab(text: t('routes')),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                ListView(
                  padding: const EdgeInsets.all(18),
                  children: [
                    FilledButton.icon(
                      onPressed: () => _showCarEditor(context, store, null),
                      icon: const Icon(Icons.add),
                      label: Text(t('addCar')),
                    ),
                    const SizedBox(height: 10),
                    for (final car in store.cars)
                      Card(
                        child: ListTile(
                          title: Text(car['model']),
                          subtitle: Text(
                            '${car['edition']} · ${store.money(car['rate'])} · ${t(car['active'] == true ? 'active' : 'inactive')}',
                          ),
                          trailing: const Icon(Icons.edit_outlined),
                          onTap: () => _showCarEditor(context, store, car),
                        ),
                      ),
                  ],
                ),
                OrdersView(store: store, admin: true),
                _RentalSettings(store),
                _ExtraSettings(store),
                RouteAdmin(store: store),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RentalSettings extends StatefulWidget {
  const _RentalSettings(this.store);
  final TrailStore store;
  @override
  State<_RentalSettings> createState() => _RentalSettingsState();
}

class _RentalSettingsState extends State<_RentalSettings> {
  late final Json fields = Json.of(widget.store.settings);
  late final controllers = {
    for (final key in ['driverRate', 'usdRate', 'commission'])
      key: TextEditingController(text: fields[key].toString()),
  };

  @override
  void dispose() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final t = s.t;
    return ListView(
      padding: const EdgeInsets.all(18),
      children: [
        SectionTitle(t('settings')),
        const SizedBox(height: 10),
        for (final key in ['self', 'driver', 'market'])
          SwitchListTile(
            title: Text(t(key)),
            value: fields[key],
            contentPadding: EdgeInsets.zero,
            onChanged: (value) => setState(() => fields[key] = value),
          ),
        for (final entry in controllers.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextField(
              controller: entry.value,
              keyboardType: TextInputType.numberWithOptions(
                decimal: entry.key == 'usdRate',
              ),
              decoration: InputDecoration(
                labelText: t(entry.key),
                suffixText: entry.key == 'commission' ? '%' : null,
              ),
            ),
          ),
        FilledButton(
          onPressed: s.busy
              ? null
              : () async {
                  final ok = await s.mutate('settings', {
                    ...fields,
                    'driverRate': int.tryParse(controllers['driverRate']!.text),
                    'usdRate': num.tryParse(
                      controllers['usdRate']!.text.replaceAll(',', '.'),
                    ),
                    'commission': int.tryParse(controllers['commission']!.text),
                  });
                  if (context.mounted) {
                    notice(context, t(ok ? 'saved' : s.error ?? 'error'));
                  }
                },
          child: Text(t('save')),
        ),
      ],
    );
  }
}

Future<void> _showCarEditor(
  BuildContext context,
  TrailStore store,
  Json? car,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (_) => _CarEditor(store: store, car: car),
  );
  if (ok == true && context.mounted) notice(context, store.t('saved'));
}

class _CarEditor extends StatefulWidget {
  const _CarEditor({required this.store, this.car});
  final TrailStore store;
  final Json? car;
  @override
  State<_CarEditor> createState() => _CarEditorState();
}

class _CarEditorState extends State<_CarEditor> {
  late final controllers = {
    for (final key in ['model', 'edition', 'engine', 'seats', 'rate'])
      key: TextEditingController(text: widget.car?[key]?.toString() ?? ''),
  };
  late bool active = widget.car?['active'] ?? true;
  late String photo = widget.car?['image'] ?? '';
  bool waiting = false;
  String? error;
  @override
  void dispose() {
    for (final c in controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.store;
    final t = s.t;
    return AlertDialog(
      title: Text(
        t(
          widget.car != null
              ? 'editCar'
              : s.admin
              ? 'addCar'
              : 'listCar',
        ),
      ),
      content: SizedBox(
        width: 370,
        child: SingleChildScrollView(
          child: Column(
            children: [
              for (final entry in controllers.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: TextField(
                    enabled: !waiting,
                    controller: entry.value,
                    keyboardType: ['rate', 'seats'].contains(entry.key)
                        ? TextInputType.number
                        : TextInputType.text,
                    decoration: InputDecoration(labelText: t(entry.key)),
                  ),
                ),
              if (s.admin) ...[
                DropdownButtonFormField<String>(
                  initialValue: photo,
                  decoration: InputDecoration(labelText: t('photo')),
                  items: [
                    for (final (value, label) in [
                      ('', t('noPhoto')),
                      ('trail', 'Trail Edition'),
                      ('limited', 'Limited'),
                      ('trd', 'TRD Off-Road'),
                      ('rubicon', 'Rubicon'),
                    ])
                      DropdownMenuItem(value: value, child: Text(label)),
                  ],
                  onChanged: waiting
                      ? null
                      : (value) => setState(() => photo = value ?? ''),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(t('active')),
                  value: active,
                  onChanged: waiting
                      ? null
                      : (value) => setState(() => active = value),
                ),
              ] else
                Text(t('review')),
              if (error != null)
                Text(
                  t(error!),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              if (waiting) const LinearProgressIndicator(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: waiting ? null : () => Navigator.pop(context),
          child: Text(t('close')),
        ),
        FilledButton(
          onPressed: waiting
              ? null
              : () async {
                  setState(() {
                    waiting = true;
                    error = null;
                  });
                  final ok = await s.mutate('saveCar', {
                    'id': widget.car?['id'],
                    'active': active,
                    'image': photo,
                    for (final entry in controllers.entries)
                      entry.key: ['rate', 'seats'].contains(entry.key)
                          ? int.tryParse(entry.value.text)
                          : entry.value.text,
                  });
                  if (!context.mounted) return;
                  if (ok) {
                    Navigator.pop(context, true);
                  } else {
                    setState(() {
                      waiting = false;
                      error = s.error ?? 'error';
                    });
                  }
                },
          child: Text(t('save')),
        ),
      ],
    );
  }
}

class _ExtraSettings extends StatelessWidget {
  const _ExtraSettings(this.store);
  final TrailStore store;
  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(18),
    children: [
      FilledButton.icon(onPressed: store.busy ? null : () => edit(context, null, {}),
        icon: const Icon(Icons.add), label: Text(store.t('addExtra'))),
      for (final entry in (store.state?['extras'] as Map? ?? {}).entries)
        if (entry.value['deleted'] != true)
          ListTile(
            title: Text(entry.value['names']?[store.language] ?? store.t(entry.key as String)),
            subtitle: Text(store.money(entry.value['rate'])),
            trailing: Icon(entry.value['active'] == true ? Icons.check_circle : Icons.block),
            onTap: store.busy ? null : () => edit(context, entry.key as String, Map<String, dynamic>.from(entry.value as Map)),
          ),
    ],
  );
  Future<void> edit(BuildContext context, String? id, Json extra) async {
    final names = {for (final lang in ['ru','en','ky']) lang: TextEditingController(
      text: extra['names']?[lang] ?? (id == null ? '' : word(lang, id)))};
    final descriptions = {for (final lang in names.keys) lang: TextEditingController(text: extra['descriptions']?[lang] ?? '')};
    final rate = TextEditingController(text: (extra['rate'] ?? 0).toString());
    final stock = TextEditingController(text: extra['stock']?.toString() ?? '');
    var active = extra['active'] != false;
    var once = TrailEngine.extraOnce(id ?? '', extra);
    final cars = (extra['cars'] as List? ?? []).cast<String>().toSet();
    final result = await showDialog<Json>(context: context, builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(store.t('extras')),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final lang in names.keys) ...[
            TextField(controller: names[lang], decoration: InputDecoration(labelText: '${store.t('extraName')} ($lang)')),
            TextField(controller: descriptions[lang], decoration: InputDecoration(labelText: '${store.t('extraDescription')} ($lang)')),
          ],
          TextField(controller: rate, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'KGS')),
          TextField(controller: stock, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: store.t('extraStock'))),
          SwitchListTile(title: Text(store.t('once')), value: once, onChanged: (v) => setState(() => once = v)),
          SwitchListTile(title: Text(store.t('active')), value: active, onChanged: (v) => setState(() => active = v)),
          Text(store.t('extraCars')),
          for (final car in store.cars)
            CheckboxListTile(title: Text('${car['model']} ${car['edition']}'), value: cars.contains(car['id']),
              onChanged: (v) => setState(() { if (v == true) {cars.add(car['id'] as String);} else {cars.remove(car['id']);} })),
        ])),
        actions: [
          if (id != null) TextButton(onPressed: () => Navigator.pop(context, <String,dynamic>{'delete': true, 'id': id}), child: Text(store.t('deleteExtra'))),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(store.t('cancel'))),
          TextButton(onPressed: () {
            final price = int.tryParse(rate.text);
            final count = int.tryParse(stock.text);
            if (price == null || price < 0 || price > 100000 || (stock.text.isNotEmpty && (count == null || count < 0 || count > 10000)) ||
                names.values.any((c) => c.text.trim().isEmpty || c.text.length > 100) || descriptions.values.any((c) => c.text.length > 500)) { return; }
            Navigator.pop(context, <String,dynamic>{'id': id, 'rate': price, 'stock': count, 'active': active, 'once': once,
              'names': {for (final e in names.entries) e.key: e.value.text.trim()},
              'descriptions': {for (final e in descriptions.entries) e.key: e.value.text.trim()}, 'cars': cars.toList()});
          }, child: Text(store.t('confirm'))),
        ],
      ),
    ));
    for (final c in [...names.values, ...descriptions.values, rate, stock]) {c.dispose();}
    if (result != null && context.mounted) {
      final ok = await store.mutate(result['delete'] == true ? 'deleteExtra' : 'saveExtra', result);
      if (!ok && context.mounted) { notice(context, store.t(store.error ?? 'error')); }
    }
  }
}
