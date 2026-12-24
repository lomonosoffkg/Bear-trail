import 'package:flutter/material.dart';
import '../core/store.dart';
import '../core/engine.dart';
import 'fleet.dart';
import 'style.dart';


class RoutesView extends StatelessWidget {
  const RoutesView({super.key, required this.store, required this.onBooked});
  final TrailStore store;
  final VoidCallback onBooked;
  @override
  Widget build(BuildContext context) {
    final lang = store.language;
    final t = store.t;
    return ListView(padding: const EdgeInsets.all(18), children: [
      SectionTitle(t('routes')),
      const SizedBox(height: 8),
      Text(t('routeRentalLimit'), style: const TextStyle(color: sand)),
      const SizedBox(height: 12),
      for (final route in store.list('routes').where((r) => r['active'] == true))
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            if ((route['photo'] as String? ?? '').isNotEmpty)
              Image.network(route['photo'], height: 160, width: double.infinity, fit: BoxFit.cover,
                errorBuilder: (_, error, stack) => const Icon(Icons.terrain, color: sand, size: 32))
            else const Icon(Icons.terrain, color: sand, size: 32),
            SectionTitle(route['fields']['name'][lang]),
            Text(route['fields']['duration'][lang], style: const TextStyle(color: sand)),
            const SizedBox(height: 8),
            Text(route['fields']['path'][lang]),
            const SizedBox(height: 8),
            Text('${t('routeSeason')}: ${route['fields']['season'][lang]}'),
            Text('${t('routeGear')}: ${route['fields']['gear'][lang]}'),
            ExpansionTile(title: Text(t('routePlan')), children: [
              Text(route['fields']['plan']?[lang] ?? ''),
              Text(route['fields']['stops']?[lang] ?? ''),
              for (final key in ['map','video','gpx'])
                if ((route[key] as String? ?? '').isNotEmpty)
                  SelectableText('${t('routeLink$key')}: ${route[key]}'),
            ]),
            const SizedBox(height: 12),
            FilledButton(onPressed: store.busy || store.cars.isEmpty ? null : () async {
              final id = await showDialog<String>(context: context, builder: (context) => SimpleDialog(
                title: Text(t('routeCars')),
                children: [
                  for (final car in store.cars)
                    if (car['active'] == true)
                      SimpleDialogOption(onPressed: () => Navigator.pop(context, car['id'] as String),
                        child: Text('${car['model']} · ${car['edition']}')),
                ],
              ));
              if (id == null || !context.mounted) return;
              final booked = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => VehicleView(store: store, id: id)));
              if (booked == true && context.mounted) onBooked();
            }, child: Text(t('routeCars'))),
          ],
        ))),
      Text(t('routeWarning'), style: const TextStyle(color: muted)),
    ]);
  }
}

class RouteAdmin extends StatelessWidget {
  const RouteAdmin({super.key, required this.store});
  final TrailStore store;
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(18), children: [
    FilledButton.icon(onPressed: store.busy ? null : () => edit(context, {}), icon: const Icon(Icons.add), label: Text(store.t('routeAdd'))),
    for (final route in store.list('routes'))
      ListTile(title: Text(route['fields']['name'][store.language]), trailing: Icon(route['active'] == true ? Icons.check_circle : Icons.block),
        onTap: store.busy ? null : () => edit(context, route)),
  ]);
  Future<void> edit(BuildContext context, Json route) async {
    const keys = ['name','duration','path','season','gear','plan','stops'];
    const langs = ['ru','en','ky'];
    final controllers = {for (final k in keys) for (final l in langs) '$k-$l': TextEditingController(text: route['fields']?[k]?[l] ?? '')};
    final links = {for (final k in ['photo','video','gpx','map']) k: TextEditingController(text: route[k] ?? '')};
    var active = route['active'] != false;
    final result = await showDialog<Json>(context: context, builder: (context) => StatefulBuilder(builder: (context,setState) => AlertDialog(
      title: Text(store.t('routes')),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        SwitchListTile(title: Text(store.t('active')), value: active, onChanged: (v) => setState(() => active = v)),
        for (final k in keys) for (final l in langs)
          TextField(controller: controllers['$k-$l'], maxLines: k == 'plan' || k == 'stops' ? 3 : 1,
            decoration: InputDecoration(labelText: '${store.t('routeField$k')} ($l)')),
        for (final k in links.keys)
          TextField(controller: links[k], decoration: InputDecoration(labelText: store.t('routeLink$k'))),
      ])),
      actions: [
        if (route['id'] != null) TextButton(onPressed: () => Navigator.pop(context, <String,dynamic>{'delete':true,'id':route['id']}), child: Text(store.t('deleteExtra'))),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(store.t('cancel'))),
        TextButton(onPressed: () {
          if (langs.any((l) => controllers['name-$l']!.text.trim().isEmpty)) { return; }
          Navigator.pop(context, <String,dynamic>{'id':route['id'],'active':active,
            'fields': {for(final k in keys) k: {for(final l in langs) l: controllers['$k-$l']!.text.trim()}},
            for(final k in links.keys) k: links[k]!.text.trim()});
        }, child: Text(store.t('confirm'))),
      ],
    )));
    for (final c in [...controllers.values,...links.values]) { c.dispose(); }
    if (result != null && context.mounted) {
      final ok = await store.mutate(result['delete'] == true ? 'deleteRoute' : 'saveRoute',result);
      if (!ok && context.mounted) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(store.t(store.error ?? 'error')))); }
    }
  }
}
