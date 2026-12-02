import 'package:flutter/material.dart';
import '../core/store.dart';
import 'fleet.dart';
import 'style.dart';

const itineraries = [[["Ала-Арча","Ala-Archa","Ала-Арча"],["1 день · лёгкий","1 day · easy","1 күн · жеңил"],["Бишкек → Ала-Арча → Бишкек","Bishkek → Ala-Archa → Bishkek","Бишкек → Ала-Арча → Бишкек"],["Круглый год, по погоде","Year-round, weather permitting","Жыл бою, аба ырайына жараша"],["Тёплая одежда, аптечка","Warm clothing, first aid kit","Жылуу кийим, аптечка"]],[["Иссык-Куль","Issyk-Kul","Ысык-Көл"],["4–5 дней · умеренный","4–5 days · moderate","4–5 күн · орточо"],["Бишкек → Бурана → Боконбаево → Сказка → Каракол → Чолпон-Ата → Бишкек","Bishkek → Burana → Bokonbaevo → Skazka → Karakol → Cholpon-Ata → Bishkek","Бишкек → Бурана → Бөкөнбаев → Сказка → Каракол → Чолпон-Ата → Бишкек"],["Май–сентябрь","May–September","Май–сентябрь"],["Холодильник, кемпинговый комплект","Fridge, camping kit","Муздаткыч, кемпинг жабдыктары"]],[["Сон-Куль","Son-Kul","Соң-Көл"],["3–4 дня · повышенная сложность","3–4 days · challenging","3–4 күн · татаал"],["Бишкек → Кочкор → Сон-Куль → Кочкор → Бишкек","Bishkek → Kochkor → Son-Kul → Kochkor → Bishkek","Бишкек → Кочкор → Соң-Көл → Кочкор → Бишкек"],["Июнь–сентябрь, при открытых перевалах","June–September, passes permitting","Июнь–сентябрь, ашуулар ачык болсо"],["Тёплый спальник, спутниковая связь","Warm sleeping bag, satellite communications","Жылуу уктоочу кап, спутник байланышы"]],[["Таш-Рабат","Tash Rabat","Таш-Рабат"],["4–5 дней · повышенная сложность","4–5 days · challenging","4–5 күн · татаал"],["Бишкек → Кочкор → Нарын → Таш-Рабат → Нарын → Бишкек","Bishkek → Kochkor → Naryn → Tash Rabat → Naryn → Bishkek","Бишкек → Кочкор → Нарын → Таш-Рабат → Нарын → Бишкек"],["Июнь–сентябрь","June–September","Июнь–сентябрь"],["Запас воды, тёплая одежда, связь","Water, warm clothing, communications","Суу, жылуу кийим, байланыш"]],[["Джети-Огуз и Барскоон","Jeti-Oguz and Barskoon","Жети-Өгүз жана Барскоон"],["3–4 дня · умеренный","3–4 days · moderate","3–4 күн · орточо"],["Бишкек → Барскоон → Джети-Огуз → Каракол → Бишкек","Bishkek → Barskoon → Jeti-Oguz → Karakol → Bishkek","Бишкек → Барскоон → Жети-Өгүз → Каракол → Бишкек"],["Июнь–сентябрь","June–September","Июнь–сентябрь"],["Аптечка, кемпинговый комплект","First aid kit, camping kit","Аптечка, кемпинг жабдыктары"]]];

class RoutesView extends StatelessWidget {
  const RoutesView({super.key, required this.store, required this.onBooked});
  final TrailStore store;
  final VoidCallback onBooked;
  @override
  Widget build(BuildContext context) {
    final lang = ['ru','en','ky'].indexOf(store.language);
    final t = store.t;
    return ListView(padding: const EdgeInsets.all(18), children: [
      SectionTitle(t('routes')),
      const SizedBox(height: 12),
      for (final route in itineraries)
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.terrain, color: sand, size: 32),
            SectionTitle(route[0][lang]),
            Text(route[1][lang], style: const TextStyle(color: sand)),
            const SizedBox(height: 8),
            Text(route[2][lang]),
            const SizedBox(height: 8),
            Text('${t('routeSeason')}: ${route[3][lang]}'),
            Text('${t('routeGear')}: ${route[4][lang]}'),
            const SizedBox(height: 12),
            FilledButton(onPressed: () async {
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
