/// Words that say how much, when or which way, and never what for (ADR 0038).
///
/// The number, currency, date and verb lists follow the parser's tables, which
/// live on the server; `test/fixtures/category_words.json` carries those tables
/// and the suite fails when a word of theirs would be offered. All are written
/// with «е» for «ё».
library;

Set<String> _set(String words) =>
    words.split(' ').where((word) => word.isNotEmpty).toSet();

/// Numbers written as words. German compounds are recognised by their build.
final Set<String> numeralWords = _set(
  'acht achtzehn achtzig anderthalb drei dreissig dreizehn eight '
  'eighteen eighty ein eineinhalb eins eleven elf fifteen fifty five '
  'forty four fourteen fünf fünfzehn fünfzig grand hundert hundred '
  'million millionen millions neun neunzehn neunzig nine nineteen '
  'ninety null one sechs sechzehn sechzig seven seventeen seventy '
  'sieben siebzehn siebzig six sixteen sixty tausend ten thirteen '
  'thirty thousand thousands three twelve twenty two vier vierzehn '
  'vierzig zehn zero zwanzig zwei zwölf восемнадцать восемь восемьдесят '
  'восемьсот восьми восьмидесяти восьмисот вісім вісімдесят '
  'вісімнадцять вісімсот два двадцати двадцать двадцяти двадцять '
  'дванадцять две двенадцать двести двох двохсот двух двухсот дві '
  'двісті девяноста девяносто девяти девятисот девятнадцать '
  'девятнадцять девятсот девять девятьсот десяти десять миллион '
  'миллиона миллионов миллиону мільйон мільйона мільйони мільйонів ноль '
  'нуль один одинадцять одиннадцать одна одне одно одну полтора полторы '
  'пятдесят пяти пятидесяти пятисот пятнадцать пятнадцять пятсот пять '
  'пятьдесят пятьсот півтора півтори семи семидесяти семисот семнадцать '
  'семь семьдесят семьсот сорок сорока ста сто сім сімдесят сімнадцять '
  'сімсот тисяч тисяча тисячею тисячу тисячі трех трехсот три тридцати '
  'тридцать тридцяти тридцять тринадцать тринадцять триста трьох '
  'трьохсот тысяч тысяча тысячей тысячи тысячу четыре четыреста четырех '
  'четырехсот четырнадцать чотири чотириста чотирнадцять чотирьох '
  'чотирьохсот шести шестидесяти шестисот шестнадцать шесть шестьдесят '
  'шестьсот шістдесят шістнадцять шістсот шість ',
);

/// Currencies, in every form the parser knows.
final Set<String> currencyNames = _set(
  'buck bucks cent cents chf cny crown crowns czk dollar dollars eur '
  'euro euros franc francs franken gbp griwna griwnas hryvnas hryvnia '
  'hryvnias hryvnya hryvnyas hrywnia hrywnja hrywnjas ils jpy koruna '
  'krona krone kronen kroner kronor kzt lari lira liras pence penny '
  'pfund pln pound pounds quid rouble roubles rub rubel ruble rubles '
  'rupee rupees rupie rupien schekel shekel shekels tenge uah usd yen '
  'yuan zloty zlotys złoty бакс баксов баксів гривен гривень гривна '
  'гривне гривну гривны гривню гривня гривнях гривні грн долар долара '
  'доларах долари доларів доллар доллара долларам долларах долларов '
  'евро злотий злотих злотого злотые злотый злотых злоті иен иена иены '
  'копеек копейка копейки копійка копійки копійок крон крона кронами '
  'кронах кроне крони крону кроны лари ларі лир лира лиры лір ліра ліри '
  'руб рублей рубль рубля рублям рублях рублі рублів тенге франк франка '
  'франкам франки франков франків фунт фунта фунтам фунти фунтов фунтів '
  'цент цента центи центов центів шекелей шекель шекеля шекелі шекелів '
  'юаней юань юаня юані юанів євро єна єни ',
);

/// Months, weekdays, stretches of time and ordinal days.
final Set<String> dateWords = _set(
  'april august before day days december dezember dienstag donnerstag '
  'eighteenth eighth eleventh februar february fifteenth fifth first '
  'fourteenth fourth freitag friday gestern heute hour hours jahr jahre '
  'jahren januar january juli july june juni maerz mai march may minute '
  'minuten minutes mittwoch monat monate monaten monday montag month '
  'months märz nineteenth ninth november october oktober samstag '
  'saturday second september seventeenth seventh sixteenth sixth '
  'sonnabend sonntag stunde stunden sunday tag tage tagen tenth the '
  'third thirteenth thirtieth thursday today tuesday twelfth twentieth '
  'vorgestern wednesday week weeks woche wochen year years yesterday '
  'август августа апрель апреля березень березня вересень вересня '
  'восемнадцатого воскресенье восьмого вторник второго вчера вчора '
  'вівторок вісімнадцятого год года годин години годину грудень грудня '
  'двадцатого двадцятого дванадцятого двенадцатого девятнадцатого '
  'девятнадцятого девятого декабрь декабря день десятого дней дня дні '
  'днів другого жовтень жовтня июль июля июнь июня квітень квітня лет '
  'липень липня листопад листопада лютий лютого май март марта мая '
  'месяц месяца месяцев минут минуту минуты місяць місяця місяці '
  'місяців недели недель неделю неділю неділя ноябрь ноября '
  'одинадцятого одиннадцатого октябрь октября первого першого поза '
  'позавчера позавчора позаучора понедельник понеділок пятнадцатого '
  'пятнадцятого пятница пятницу пятницю пятниця пятого роки року років '
  'рік сегодня седьмого семнадцатого сентябрь сентября середа середу '
  'серпень серпня среда среду суббота субботу субота суботу сьогодні '
  'сьомого сімнадцятого січень січня тиждень тижня тижні тижнів травень '
  'травня третьего третього тридцатого тридцятого тринадцатого '
  'тринадцятого учора февраль февраля хвилин хвилини хвилину час часа '
  'часов червень червня четвер четверг четвертого четырнадцатого '
  'чотирнадцятого шестнадцатого шестого шостого шістнадцятого январь '
  'января ',
);

/// What says that money came or went. Nouns a category can be about, like
/// «премия», are not here.
final Set<String> directionWords = _set(
  'abgebucht ausbezahlt ausgabe ausgegeben ausgezahlt bekam bekommen '
  'bestellt bezahlt bought buy charged cost earned earnings eingegangen '
  'einkommen einnahme erhalten erhielt erstattet expense gave gekauft '
  'gezahlt gutgeschrieben income kauf kaufte ordered paid payout '
  'purchas received reimburs sold spend spent verdient verkauft zahlte '
  'überwiesen вернули виплата виплатили витрата витратив витратила '
  'витрачено выплата выплатили віддав віддала дал дала дали доход дохід '
  'заказал заказала замовив замовила заплатив заплатил заплатила '
  'заработал заработала заробив заробила купив купил купила надходження '
  'надійшло одержав одержала оплата оплатив оплатил оплатила отдал '
  'отдала отримав отримала отримано перевел перевела перевели повернули '
  'подарил подарила подарили подарував подарувала подарували получено '
  'получил получила поступил поступила поступили поступило поступление '
  'потратил потратила потрачено приход пришел пришла пришли пришло '
  'продав продал продала продали продано пішло расход скинул скинула '
  'скинули списал списали списано сплатив сплатила трата ушло ',
);

/// Prepositions, pronouns, helpers, and vague times.
final Set<String> smallWords = _set(
  'abend abends about ago all also and are auch auf aus been bei beim '
  'bin but das dem den der des did die dir does eine einem einen einer '
  'eines evening for from für get got habe haben had has hat hatte have '
  'her his ich ihm ihr into ist its just kürzlich last letzte letzten '
  'letzter mein meine meinem meinen meiner mich mir mit morgen morgens '
  'morning nach neulich noch not nur off onto our out over recently sie '
  'sind some that the their them these they this those tonight und uns '
  'unser unsere unter vergangenen von vorige vorigen war was went were '
  'wir with wurde you your zum zur über або але без був була були було '
  'был была были было біля ввечері весь вечером вместо вона вони вранці '
  'все всего всього вся від він где для днем днями днях его ему еще '
  'замість или как мені минула минуле минулий минулого минулу мне мого '
  'мое моего моей мои мой моя моє моєї мої мій над надо назад нам нас '
  'наш наша недавно неделе ней нещодавно них ночью нужно около перед '
  'под после последнее последний последнюю потом потім при приблизно '
  'примерно про прошлое прошлой прошлом прошлую прошлый після ради '
  'ранку себе себя собі сразу там тебе теж тоже тому треба тут уже '
  'утром хочу цей ця ці через что эта эти это этот ',
);

/// Category names that say nothing about what is inside.
final Set<String> vagueNames = _set(
  'allgemein andere anderes general misc miscellaneous other others '
  'sonstige sonstiges various verschiedenes другие другое остальное '
  'прочее прочие разное разные решта різне інше інші ',
);
