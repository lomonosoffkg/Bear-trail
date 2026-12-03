const defaultRoutes = [
  {
    "id": "route1",
    "active": true,
    "fields": {
      "name": {
        "ru": "Ала-Арча",
        "en": "Ala-Archa",
        "ky": "Ала-Арча"
      },
      "duration": {
        "ru": "1 день · лёгкий",
        "en": "1 day · easy",
        "ky": "1 күн · жеңил"
      },
      "path": {
        "ru": "Бишкек → Ала-Арча → Бишкек",
        "en": "Bishkek → Ala-Archa → Bishkek",
        "ky": "Бишкек → Ала-Арча → Бишкек"
      },
      "season": {
        "ru": "Круглый год, по погоде",
        "en": "Year-round, weather permitting",
        "ky": "Жыл бою, аба ырайына жараша"
      },
      "gear": {
        "ru": "Тёплая одежда, аптечка",
        "en": "Warm clothing, first aid kit",
        "ky": "Жылуу кийим, аптечка"
      },
      "plan": {
        "ru": "День 1: Ала-Арча, прогулка и возвращение.",
        "en": "Day 1: Ala-Archa, walk and return.",
        "ky": "1-күн: Ала-Арча, сейилдөө жана кайтуу."
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "route2",
    "active": true,
    "fields": {
      "name": {
        "ru": "Иссык-Куль",
        "en": "Issyk-Kul",
        "ky": "Ысык-Көл"
      },
      "duration": {
        "ru": "4–5 дней · умеренный",
        "en": "4–5 days · moderate",
        "ky": "4–5 күн · орточо"
      },
      "path": {
        "ru": "Бишкек → Бурана → Боконбаево → Сказка → Каракол → Чолпон-Ата → Бишкек",
        "en": "Bishkek → Burana → Bokonbaevo → Skazka → Karakol → Cholpon-Ata → Bishkek",
        "ky": "Бишкек → Бурана → Бөкөнбаев → Сказка → Каракол → Чолпон-Ата → Бишкек"
      },
      "season": {
        "ru": "Май–сентябрь",
        "en": "May–September",
        "ky": "Май–сентябрь"
      },
      "gear": {
        "ru": "Холодильник, кемпинговый комплект",
        "en": "Fridge, camping kit",
        "ky": "Муздаткыч, кемпинг жабдыктары"
      },
      "plan": {
        "ru": "День 1: Бурана, Боконбаево.\nДень 2: Сказка, Барскоон.\nДень 3: Каракол.\nДень 4: Чолпон-Ата, Бишкек.",
        "en": "Day 1: Burana, Bokonbaevo.\nDay 2: Skazka, Barskoon.\nDay 3: Karakol.\nDay 4: Cholpon-Ata, Bishkek.",
        "ky": "1-күн: Бурана, Бөкөнбаев.\n2-күн: Сказка, Барскоон.\n3-күн: Каракол.\n4-күн: Чолпон-Ата, Бишкек."
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "route3",
    "active": true,
    "fields": {
      "name": {
        "ru": "Сон-Куль",
        "en": "Son-Kul",
        "ky": "Соң-Көл"
      },
      "duration": {
        "ru": "3–4 дня · повышенная сложность",
        "en": "3–4 days · challenging",
        "ky": "3–4 күн · татаал"
      },
      "path": {
        "ru": "Бишкек → Кочкор → Сон-Куль → Кочкор → Бишкек",
        "en": "Bishkek → Kochkor → Son-Kul → Kochkor → Bishkek",
        "ky": "Бишкек → Кочкор → Соң-Көл → Кочкор → Бишкек"
      },
      "season": {
        "ru": "Июнь–сентябрь, при открытых перевалах",
        "en": "June–September, passes permitting",
        "ky": "Июнь–сентябрь, ашуулар ачык болсо"
      },
      "gear": {
        "ru": "Тёплый спальник, спутниковая связь",
        "en": "Warm sleeping bag, satellite communications",
        "ky": "Жылуу уктоочу кап, спутник байланышы"
      },
      "plan": {
        "ru": "День 1: Кочкор.\nДень 2: Сон-Куль, юрточный лагерь.\nДень 3: возвращение через Кочкор.",
        "en": "Day 1: Kochkor.\nDay 2: Son-Kul, yurt camp.\nDay 3: return via Kochkor.",
        "ky": "1-күн: Кочкор.\n2-күн: Соң-Көл, боз үй лагери.\n3-күн: Кочкор аркылуу кайтуу."
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "route4",
    "active": true,
    "fields": {
      "name": {
        "ru": "Таш-Рабат",
        "en": "Tash Rabat",
        "ky": "Таш-Рабат"
      },
      "duration": {
        "ru": "4–5 дней · повышенная сложность",
        "en": "4–5 days · challenging",
        "ky": "4–5 күн · татаал"
      },
      "path": {
        "ru": "Бишкек → Кочкор → Нарын → Таш-Рабат → Нарын → Бишкек",
        "en": "Bishkek → Kochkor → Naryn → Tash Rabat → Naryn → Bishkek",
        "ky": "Бишкек → Кочкор → Нарын → Таш-Рабат → Нарын → Бишкек"
      },
      "season": {
        "ru": "Июнь–сентябрь",
        "en": "June–September",
        "ky": "Июнь–сентябрь"
      },
      "gear": {
        "ru": "Запас воды, тёплая одежда, связь",
        "en": "Water, warm clothing, communications",
        "ky": "Суу, жылуу кийим, байланыш"
      },
      "plan": {
        "ru": "День 1: Кочкор.\nДень 2: Нарын.\nДень 3: Таш-Рабат.\nДень 4–5: возвращение.",
        "en": "Day 1: Kochkor.\nDay 2: Naryn.\nDay 3: Tash Rabat.\nDays 4–5: return.",
        "ky": "1-күн: Кочкор.\n2-күн: Нарын.\n3-күн: Таш-Рабат.\n4–5-күн: кайтуу."
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "route5",
    "active": true,
    "fields": {
      "name": {
        "ru": "Джети-Огуз и Барскоон",
        "en": "Jeti-Oguz and Barskoon",
        "ky": "Жети-Өгүз жана Барскоон"
      },
      "duration": {
        "ru": "3–4 дня · умеренный",
        "en": "3–4 days · moderate",
        "ky": "3–4 күн · орточо"
      },
      "path": {
        "ru": "Бишкек → Барскоон → Джети-Огуз → Каракол → Бишкек",
        "en": "Bishkek → Barskoon → Jeti-Oguz → Karakol → Bishkek",
        "ky": "Бишкек → Барскоон → Жети-Өгүз → Каракол → Бишкек"
      },
      "season": {
        "ru": "Июнь–сентябрь",
        "en": "June–September",
        "ky": "Июнь–сентябрь"
      },
      "gear": {
        "ru": "Аптечка, кемпинговый комплект",
        "en": "First aid kit, camping kit",
        "ky": "Аптечка, кемпинг жабдыктары"
      },
      "plan": {
        "ru": "День 1: Барскоон.\nДень 2: Джети-Огуз.\nДень 3–4: Каракол и возвращение.",
        "en": "Day 1: Barskoon.\nDay 2: Jeti-Oguz.\nDays 3–4: Karakol and return.",
        "ky": "1-күн: Барскоон.\n2-күн: Жети-Өгүз.\n3–4-күн: Каракол жана кайтуу."
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "kel-suu",
    "active": false,
    "fields": {
      "name": {
        "ru": "Кель-Суу",
        "en": "Kel-Suu",
        "ky": "Көл-Суу"
      },
      "path": {
        "ru": "Нарын → Кок-Кыя",
        "en": "Naryn → Kok-Kiya",
        "ky": "Нарын → Көк-Кыя"
      },
      "plan": {
        "ru": "Уточнить пограничный пропуск, состояние дороги и погоду.",
        "en": "Confirm border permit, road conditions and weather.",
        "ky": "Чек ара уруксатын, жолду жана аба ырайын тактаңыз."
      },
      "duration": {
        "ru": "Уточняется",
        "en": "Pending",
        "ky": "Такталууда"
      },
      "season": {
        "ru": "По погоде",
        "en": "Weather permitting",
        "ky": "Аба ырайына жараша"
      },
      "gear": {
        "ru": "Аптечка, вода, связь",
        "en": "First aid, water, communications",
        "ky": "Аптечка, суу, байланыш"
      },
      "stops": {
        "ru": "Уточняются",
        "en": "Pending",
        "ky": "Такталууда"
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "altyn-arashan",
    "active": false,
    "fields": {
      "name": {
        "ru": "Алтын-Арашан",
        "en": "Altyn Arashan",
        "ky": "Алтын-Арашан"
      },
      "path": {
        "ru": "Каракол → Ак-Суу",
        "en": "Karakol → Ak-Suu",
        "ky": "Каракол → Ак-Суу"
      },
      "plan": {
        "ru": "Проверить проходимость горной дороги; местный транспорт или пеший маршрут.",
        "en": "Check mountain road conditions; local transport or hiking.",
        "ky": "Тоолуу жолду текшериңиз; жергиликтүү унаа же жөө жүрүү."
      },
      "duration": {
        "ru": "Уточняется",
        "en": "Pending",
        "ky": "Такталууда"
      },
      "season": {
        "ru": "По погоде",
        "en": "Weather permitting",
        "ky": "Аба ырайына жараша"
      },
      "gear": {
        "ru": "Аптечка, вода, связь",
        "en": "First aid, water, communications",
        "ky": "Аптечка, суу, байланыш"
      },
      "stops": {
        "ru": "Уточняются",
        "en": "Pending",
        "ky": "Такталууда"
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "padysha-ata",
    "active": false,
    "fields": {
      "name": {
        "ru": "Падыша-Ата",
        "en": "Padysha-Ata",
        "ky": "Падыша-Ата"
      },
      "path": {
        "ru": "Джалал-Абадская область",
        "en": "Jalal-Abad region",
        "ky": "Жалал-Абад облусу"
      },
      "plan": {
        "ru": "Уточнить правила посещения заповедника.",
        "en": "Confirm reserve access rules.",
        "ky": "Коруктун эрежелерин тактаңыз."
      },
      "duration": {
        "ru": "Уточняется",
        "en": "Pending",
        "ky": "Такталууда"
      },
      "season": {
        "ru": "По погоде",
        "en": "Weather permitting",
        "ky": "Аба ырайына жараша"
      },
      "gear": {
        "ru": "Аптечка, вода, связь",
        "en": "First aid, water, communications",
        "ky": "Аптечка, суу, байланыш"
      },
      "stops": {
        "ru": "Уточняются",
        "en": "Pending",
        "ky": "Такталууда"
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "teshik-tash",
    "active": false,
    "fields": {
      "name": {
        "ru": "Тешик-Таш",
        "en": "Teshik-Tash",
        "ky": "Тешик-Таш"
      },
      "path": {
        "ru": "Местоположение уточняется",
        "en": "Location pending verification",
        "ky": "Жайгашкан жери такталууда"
      },
      "plan": {
        "ru": "Не использовать для навигации до проверки.",
        "en": "Do not navigate until verified.",
        "ky": "Такталганча навигация үчүн колдонбоңуз."
      },
      "duration": {
        "ru": "Уточняется",
        "en": "Pending",
        "ky": "Такталууда"
      },
      "season": {
        "ru": "По погоде",
        "en": "Weather permitting",
        "ky": "Аба ырайына жараша"
      },
      "gear": {
        "ru": "Аптечка, вода, связь",
        "en": "First aid, water, communications",
        "ky": "Аптечка, суу, байланыш"
      },
      "stops": {
        "ru": "Уточняются",
        "en": "Pending",
        "ky": "Такталууда"
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  },
  {
    "id": "issyk-south",
    "active": false,
    "fields": {
      "name": {
        "ru": "Южный берег Иссык-Куля",
        "en": "Issyk-Kul south shore",
        "ky": "Ысык-Көлдүн түштүк жээги"
      },
      "path": {
        "ru": "Боконбаево → Сказка → Барскоон",
        "en": "Bokonbaevo → Skazka → Barskoon",
        "ky": "Бөкөнбаев → Сказка → Барскоон"
      },
      "plan": {
        "ru": "Проверить состояние подъездов и прогноз.",
        "en": "Check access roads and forecast.",
        "ky": "Кирүүчү жолдорду жана аба ырайын текшериңиз."
      },
      "duration": {
        "ru": "Уточняется",
        "en": "Pending",
        "ky": "Такталууда"
      },
      "season": {
        "ru": "По погоде",
        "en": "Weather permitting",
        "ky": "Аба ырайына жараша"
      },
      "gear": {
        "ru": "Аптечка, вода, связь",
        "en": "First aid, water, communications",
        "ky": "Аптечка, суу, байланыш"
      },
      "stops": {
        "ru": "Уточняются",
        "en": "Pending",
        "ky": "Такталууда"
      }
    },
    "photo": "",
    "video": "",
    "gpx": "",
    "map": ""
  }
];
