import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/gateway.dart';
import 'core/store.dart';
import 'features/fleet.dart';
import 'features/profile.dart';
import 'features/style.dart';
import 'features/routes.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = SharedPreferencesAsync();
  final store = TrailStore(
    gateway: apiUrl.isEmpty ? DemoGateway(prefs) : ApiGateway(apiUrl),
    prefs: prefs,
  );
  runApp(BearTrail(store: store));
  store.initialize();
}

class BearTrail extends StatelessWidget {
  const BearTrail({super.key, required this.store});
  final TrailStore store;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => MaterialApp(
      title: 'Bear Trail',
      debugShowCheckedModeBanner: false,
      theme: trailTheme(),
      locale: Locale(store.language == 'en' ? 'en' : 'ru'),
      supportedLocales: const [Locale('ru'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Home(store: store),
    ),
  );
}

class Home extends StatefulWidget {
  const Home({super.key, required this.store});
  final TrailStore store;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int index = 0;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(
      onResume: () {
        if (widget.store.state != null) widget.store.refresh();
      },
    );
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final selected = store.admin || index < 4 ? index : 0;
    final t = store.t;
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final content = SafeArea(
        bottom: false,
        child: store.state == null
            ? Center(
                child: store.busy || store.error == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(t(store.error!)),
                          const SizedBox(height: 16),
                          FilledButton(
                            onPressed: store.initialize,
                            child: Text(t('retry')),
                          ),
                        ],
                      ),
              )
            : switch (selected) {
                1 => OrdersView(store: store),
                2 => ProfileView(store: store),
                3 => RoutesView(store: store, onBooked: () => setState(() => index = 1)),
                4 => AdminView(store: store),
                _ => FleetView(
                  store: store,
                  onBooked: () => setState(() => index = 1),
                ),
              },
      );
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 22,
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: sand,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.terrain, color: ink, size: 25),
            ),
            const SizedBox(width: 10),
            const Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'BEAR TRAIL',
                  style: TextStyle(
                    fontFamily: 'Oswald',
                    fontWeight: FontWeight.w700,
                    fontSize: 23,
                    letterSpacing: 1.7,
                  ),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => store.preferences(
              currency: store.currency == 'KGS' ? 'USD' : 'KGS',
            ),
            child: Text(
              store.currency,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: t('language'),
            icon: const Icon(Icons.language),
            onSelected: (value) => store.preferences(language: value),
            itemBuilder: (_) => [
              for (final (code, label) in [
                ('ru', 'Русский'),
                ('en', 'English'),
                ('ky', 'Кыргызча'),
              ])
                CheckedPopupMenuItem(
                  value: code,
                  checked: code == store.language,
                  child: Text(label),
                ),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: wide ? Row(children: [
        NavigationRail(
          extended: true,
          selectedIndex: selected,
          onDestinationSelected: (value) {
            setState(() => index = value);
            if (store.state != null && !store.demo) store.refresh();
          },
          destinations: [
            NavigationRailDestination(icon: const Icon(Icons.explore), label: Text(t('fleet'))),
            NavigationRailDestination(icon: const Icon(Icons.calendar_today), label: Text(t('orders'))),
            NavigationRailDestination(icon: const Icon(Icons.person), label: Text(t('profile'))),
            NavigationRailDestination(icon: const Icon(Icons.route), label: Text(t('routes'))),
            if (store.admin) NavigationRailDestination(icon: const Icon(Icons.tune), label: Text(t('admin'))),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1200), child: content))),
      ]) : content,
      bottomNavigationBar: wide ? null : NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: (value) {
          setState(() => index = value);
          if (widget.store.state != null && !widget.store.demo) {
            widget.store.refresh();
          }
        },
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.explore_outlined),
            selectedIcon: const Icon(Icons.explore, color: sand),
            label: t('fleet'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.calendar_today_outlined),
            selectedIcon: const Icon(Icons.event_available, color: sand),
            label: t('orders'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person, color: sand),
            label: t('profile'),
          ),
          NavigationDestination(icon: const Icon(Icons.route_outlined), label: t('routes')),
          if (store.admin)
            NavigationDestination(
              icon: const Icon(Icons.tune),
              label: t('admin'),
            ),
        ],
      ),
    );
  }
}
