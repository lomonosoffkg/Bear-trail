import 'package:flutter/material.dart';
import '../core/store.dart';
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
      const SizedBox(height: 12),
      for (final route in store.visibleRoutes)
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            if ((route['photo'] as String? ?? '').isNotEmpty)
              Image.network(route['photo'], height: 160, width: double.infinity, fit: BoxFit.cover,
                errorBuilder: (_, error, stack) => const Icon(Icons.terrain, color: expeditionOrange, size: 32))
            else const Icon(Icons.terrain, color: expeditionOrange, size: 32),
            SectionTitle(route['fields']['name'][lang]),
            Text(route['fields']['duration'][lang], style: const TextStyle(color: expeditionOrange)),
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
            FilledButton(onPressed: () async {
              final routeId = route['id'] as String;
              if (!store.canOpenRoute(routeId)) {
                return;
              }
              final id = await showDialog<String>(
                context: context,
                builder: (dialogContext) => ListenableBuilder(
                  listenable: store,
                  builder: (context, _) {
                    if (!store.canOpenRoute(routeId)) {
                      return SimpleDialog(
                        title: Text(store.t('notFound')),
                        children: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext),
                            child: Text(store.t('close')),
                          ),
                        ],
                      );
                    }
                    return SimpleDialog(
                      title: Text(store.t('routeCars')),
                      children: [
                        for (final car in store.cars)
                          if (car['active'] == true)
                            SimpleDialogOption(
                              onPressed: () {
                                if (store.canOpenRoute(routeId)) {
                                  Navigator.pop(dialogContext, car['id'] as String);
                                }
                              },
                              child: Text('${car['model']} · ${car['edition']}'),
                            ),
                      ],
                    );
                  },
                ),
              );
              if (id == null || !context.mounted || !store.canOpenRoute(routeId)) {
                return;
              }
              final booked = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => VehicleView(store: store, id: id, routeId: routeId)));
              if (booked == true && context.mounted) onBooked();
            }, child: Text(t('routeCars'))),
          ],
        ))),
      Text(t('routeWarning'), style: const TextStyle(color: muted)),
    ]);
  }
}

