import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/gateway.dart';
import 'core/store.dart';
import 'core/visibility_session.dart';
import 'features/fleet.dart';
import 'features/profile.dart';
import 'features/style.dart';
import 'features/routes.dart';

// An origin must be explicitly configured for a live build. Demo builds
// never contact the public visibility API.
VisibilitySession? _configuredVisibility() {
  const origin = String.fromEnvironment('BEAR_VISIBILITY_ORIGIN');
  if (apiUrl.isEmpty || origin.isEmpty) return null;
  if (!Platform.isAndroid && !Platform.isIOS) return null;
  final uri = Uri.tryParse(origin);
  if (uri == null) return null;
  try {
    final http = PublicVisibilityHttp(uri);
    return VisibilitySession(
      Platform.isAndroid ? VisibilityPlatform.android : VisibilityPlatform.ios,
      http.load,
    );
  } on ArgumentError {
    // A bad build setting must not hide legal or historical information.
    return null;
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = SharedPreferencesAsync();
  final store = TrailStore(
    gateway: apiUrl.isEmpty ? DemoGateway(prefs) : ApiGateway(apiUrl),
    prefs: prefs,
    visibility: _configuredVisibility(),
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
      onStateChange: (state) {
        if (state == AppLifecycleState.resumed) {
          unawaited(widget.store.resumeVisibility());
        } else {
          widget.store.suspendVisibility();
        }
      },
      onResume: () {
        if (widget.store.state != null) widget.store.refresh();
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(widget.store.resumeVisibility());
      }
    });
  }

  @override
  void dispose() {
    lifecycle.dispose();
    widget.store.suspendVisibility(notify: false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    // Stable tab IDs, not positions in the changing destination list.
    final tabs = [0, 1, 2, if (store.canShowRoutes) 3];
    // Keep existing bookings accessible when the selected section closes.
    final selected = tabs.contains(index) ? index : 1;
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
                color: expeditionOrange,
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
                _ => FleetView(
                  store: store,
                  onBooked: () => setState(() => index = 1),
                ),
              },
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tabs.indexOf(selected),
        onDestinationSelected: (value) {
          setState(() => index = tabs[value]);
          if (widget.store.state != null && !widget.store.demo) {
            widget.store.refresh();
          }
        },
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.explore_outlined),
            selectedIcon: const Icon(Icons.explore),
            label: t('fleet'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.calendar_today_outlined),
            selectedIcon: const Icon(Icons.event_available),
            label: t('orders'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            selectedIcon: const Icon(Icons.person),
            label: t('profile'),
          ),
          if (store.canShowRoutes)
            NavigationDestination(
              icon: const Icon(Icons.route_outlined),
              label: t('routes'),
            ),
        ],
      ),
    );
  }
}

class BorderPermitView extends StatefulWidget {
  const BorderPermitView({super.key, required this.language});

  final String language;

  @override
  State<BorderPermitView> createState() => _BorderPermitViewState();
}

class _BorderPermitViewState extends State<BorderPermitView> {
  final regions = <int>{};
  DateTimeRange? dates;
  int travelers = 1;
  bool urgent = false;

  String tr(String ru, String en, String ky) =>
      widget.language == 'en' ? en : (widget.language == 'ky' ? ky : ru);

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
          Text(tr('Черновик заявки', 'Application draft', 'Арыздын долбоору')),
          for (var i = 0; i < sections.length; i++)
            CheckboxListTile(
              title: Text(sections[i].$1),
              value: regions.contains(i),
              onChanged: (value) => setState(() {
                if (value == true) {
                  regions.add(i);
                } else {
                  regions.remove(i);
                }
              }),
            ),
          OutlinedButton.icon(
            icon: const Icon(Icons.date_range),
            label: Text(dates == null
                ? tr('Даты поездки', 'Travel dates', 'Сапар күндөрү')
                : '${dates!.start.toIso8601String().substring(0, 10)} — '
                    '${dates!.end.toIso8601String().substring(0, 10)}'),
            onPressed: () async {
              final now = DateTime.now();
              final today = DateTime(now.year, now.month, now.day);
              final range = await showDateRangePicker(
                context: context,
                firstDate: today,
                lastDate: DateTime(today.year + 2, today.month, today.day),
              );
              if (mounted && range != null) setState(() => dates = range);
            },
          ),
          ListTile(
            title: Text(tr('Туристы', 'Travelers', 'Туристтер')),
            subtitle: Text('$travelers'),
            leading: IconButton(
              icon: const Icon(Icons.remove),
              onPressed: travelers > 1 ? () => setState(() => travelers--) : null,
            ),
            trailing: IconButton(
              icon: const Icon(Icons.add),
              onPressed: travelers < 100 ? () => setState(() => travelers++) : null,
            ),
          ),
          SwitchListTile(
            title: Text(tr('Срочное сопровождение', 'Urgent assistance', 'Шашылыш жардам')),
            value: urgent,
            onChanged: (value) => setState(() => urgent = value),
          ),
          if (regions.length == 1)
            Text('${tr('Предварительная стоимость', 'Estimated assistance fee', 'Болжолдуу баа')}: '
                '${travelers * (urgent ? 5000 : 2500)} KGS'),
          if (regions.length > 1)
            Text(tr('Цена нескольких зон уточняется', 'Multiple-zone quote required', 'Бир нече аймактын баасы такталат')),
          FilledButton(
            onPressed: regions.isEmpty || dates == null
                ? null
                : () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(tr('Черновик готов', 'Draft ready', 'Долбоор даяр')),
                      content: Text(tr(
                        'Заявка не отправлена. Онлайн-приём ещё не подключён.',
                        'Not submitted. Online applications are not enabled yet.',
                        'Арыз жөнөтүлгөн жок. Онлайн кабыл алуу иштей элек.',
                      )),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('OK'),
                        ),
                      ],
                    ),
                  ),
            child: Text(tr('Проверить черновик', 'Review draft', 'Долбоорду текшерүү')),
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
