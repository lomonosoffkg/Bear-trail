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
          IconButton(
            tooltip: store.language == 'en' ? 'Border permits' : 'Пограничные пропуска',
            icon: const Icon(Icons.shield_outlined),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BorderPermitView(language: store.language),
              ),
            ),
          ),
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
      body: SafeArea(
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
      ),
      bottomNavigationBar: NavigationBar(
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

class BorderPermitView extends StatelessWidget {
  const BorderPermitView({super.key, required this.language});

  final String language;

  String tr(String ru, String en, String ky) =>
      language == 'en' ? en : (language == 'ky' ? ky : ru);

  @override
  Widget build(BuildContext context) {
    final sections = <(String, String)>[
      (
        tr('Нарынская область', 'Naryn region', 'Нарын облусу'),
        'Kel-Suu · Ak-Sai · Chatyr-Kul · Torugart',
      ),
      (
        tr('Иссык-Кульская область', 'Issyk-Kul region', 'Ысык-Көл облусу'),
        'Inylchek · Sary-Jaz · Khan Tengri · Karkyra',
      ),
      (tr('Ошская область', 'Osh region', 'Ош облусу'), 'Achik-Tash · Lenin Peak'),
      (tr('Баткенская область', 'Batken region', 'Баткен облусу'), ''),
      (tr('Чуйская область', 'Chuy region', 'Чүй облусу'), 'Chon-Kemin'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('BearTrail Border Permit')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            tr(
              'Помощь с пограничными пропусками',
              'Border permit assistance',
              'Чек ара уруксатын алууга жардам',
            ),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          Text(tr(
            'Услуга готовится к запуску. BearTrail не выдаёт разрешения. '
                'Необходимость пропуска уточняется для каждого маршрута.',
            'Service planned. BearTrail does not issue permits. '
                'Requirements must be checked for each itinerary.',
            'Кызмат даярдалууда. BearTrail уруксат бербейт. '
                'Ар бир маршрут боюнча талаптарды тактоо керек.',
          )),
          for (final (name, places) in sections)
            Card(
              child: ListTile(
                leading: const Icon(Icons.shield_outlined),
                title: Text(name),
                subtitle: places.isEmpty ? null : Text(places),
              ),
            ),
          const SizedBox(height: 16),
          Text(tr('Предварительные тарифы', 'Proposed fees', 'Болжолдуу баалар')),
          Text(tr(
            'Консультация — бесплатно\nСтандарт — 2500 сом\n'
                'Срочно — 5000 сом\nГруппы от 5 человек — от 2000 сом/чел.\n'
                'Несколько зон — индивидуально\nДоставка — 500 сом',
            'Consultation — free\nStandard — KGS 2500\n'
                'Urgent — KGS 5000\nGroups of 5+ — from KGS 2000/person\n'
                'Multiple zones — on request\nDelivery — KGS 500',
            'Кеңеш — акысыз\nСтандарт — 2500 сом\n'
                'Шашылыш — 5000 сом\n5+ адам — 2000 сомдон\n'
                'Бир нече аймак — келишим боюнча\nЖеткирүү — 500 сом',
          )),
          Text(tr(
            'Это проект тарифов сопровождения, не государственные пошлины. '
                'Оплата и приём заявок пока недоступны.',
            'Proposed assistance fees, not government charges. '
                'Applications and payments are not yet available.',
            'Бул мамлекеттик төлөм эмес. Арыз жана төлөм кабыл алуу азырынча жок.',
          )),
          const SizedBox(height: 16),
          Text(tr(
            'Подготовьте паспорт, даты и маршрут. Не отправляйте паспорт '
                'до запуска защищённой системы подачи.',
            'Prepare your passport, dates and itinerary. Do not send passport '
                'copies until secure submission is available.',
            'Паспорт, күндөр жана маршрут даярдаңыз. Коопсуз система '
                'ишке кирмейинче паспорт көчүрмөсүн жөнөтпөңүз.',
          )),
          const SizedBox(height: 16),
          Text(tr('Источники для уточнения', 'Sources to check', 'Тактоо булактары')),
          const SelectableText('https://elicense.gov.kg/'),
          const SelectableText('https://digitalborder.gps.gov.kg/'),
          Text(tr(
            'Скопируйте адрес в браузер. Уточните актуальные требования, '
                'сроки и пошлины до поездки.',
            'Copy the address into your browser. Confirm current requirements, '
                'processing times and fees before travel.',
            'Даректи браузерге көчүрүңүз. Сапарга чейин талаптарды, '
                'мөөнөттөрдү жана төлөмдөрдү тактаңыз.',
          )),
        ],
      ),
    );
  }
}
