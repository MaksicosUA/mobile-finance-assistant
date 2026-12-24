import 'package:flutter/foundation.dart';

/// One subject a category can be about, and the words people use for it.
@immutable
final class CategoryTopic {
  const CategoryTopic({
    required this.id,
    required this.names,
    required this.words,
    this.common = const [],
  });

  final String id;

  /// How a category about this is called, by language.
  ///
  /// The start of a word, except that three letters or fewer are the whole
  /// word: "car" is not how "care" begins.
  final Map<String, List<String>> names;

  /// What a sentence about it says, by language: starts of words, the way the
  /// parser matches them.
  final Map<String, List<String>> words;

  /// Words that are the same in every language.
  final List<String> common;
}

/// The subjects this app knows words for (ADR 0038).
///
/// The words are a copy of `test/fixtures/category_words.json`, where real
/// sentences are run through the parser against them: change both, or the
/// suites disagree. No word may start a number, a currency or a date, because
/// the parser matches starts: "hund" would file "hundert Euro" under pets.
const List<CategoryTopic> categoryTopics = [
  CategoryTopic(
    id: 'car',
    names: {
      'ru': ['авто', 'машин'],
      'uk': ['авто', 'машин'],
      'en': ['car', 'cars', 'auto', 'vehicle'],
      'de': ['auto', 'wagen', 'fahrzeug'],
    },
    words: {
      'ru': [
        'авто',
        'машин',
        'бензин',
        'топлив',
        'заправ',
        'шиномонтаж',
        'парков',
        'дизел',
        'техосмотр',
      ],
      'uk': [
        'авто',
        'машин',
        'бензин',
        'пальн',
        'заправ',
        'шиномонтаж',
        'паркув',
        'дизел',
        'техогляд',
      ],
      'en': [
        'fuel',
        'petrol',
        'gasoline',
        'diesel',
        'parking',
        'tyre',
        'carwash',
        'mechanic',
      ],
      'de': [
        'auto',
        'benzin',
        'diesel',
        'tanken',
        'getankt',
        'tankstelle',
        'parken',
        'parkplatz',
        'werkstatt',
        'reifen',
      ],
    },
  ),
  CategoryTopic(
    id: 'kids',
    names: {
      'ru': ['дети', 'детск', 'детям', 'ребен', 'ребён', 'малыш'],
      'uk': ['діти', 'дитяч', 'дітям', 'дитин', 'малюк'],
      'en': ['kid', 'kids', 'child', 'baby'],
      'de': ['kinder', 'kind', 'baby'],
    },
    words: {
      'ru': [
        'ребен',
        'ребён',
        'детск',
        'памперс',
        'подгузник',
        'коляск',
        'игрушк',
        'садик',
        'нян',
      ],
      'uk': [
        'дитяч',
        'дитин',
        'памперс',
        'підгуз',
        'візоч',
        'іграшк',
        'садоч',
        'нян',
      ],
      'en': [
        'diaper',
        'nappies',
        'toys',
        'stroller',
        'daycare',
        'kindergarten',
        'nanny',
        'babysit',
      ],
      'de': [
        'windel',
        'spielzeug',
        'kinderwagen',
        'kindergarten',
        'kita',
        'babysitter',
      ],
    },
  ),
  CategoryTopic(
    id: 'pets',
    names: {
      'ru': ['животн', 'питом', 'собак', 'кошк', 'кот'],
      'uk': ['тварин', 'собак', 'кішк', 'кіт'],
      'en': ['pet', 'pets', 'dog', 'dogs', 'cat', 'cats', 'animal'],
      'de': ['haustier', 'tiere', 'hund', 'hunde', 'katze'],
    },
    words: {
      'ru': [
        'корм',
        'ветеринар',
        'собак',
        'кошк',
        'кота',
        'зоомагазин',
        'наполнител',
      ],
      'uk': [
        'корм',
        'ветеринар',
        'собак',
        'кішк',
        'кота',
        'зоомагазин',
        'наповнювач',
      ],
      'en': ['veterinar', 'puppy', 'kitten', 'kibble', 'dog', 'litter'],
      'de': ['tierarzt', 'tierfutter', 'hundefutter', 'katze', 'haustier'],
    },
  ),
  CategoryTopic(
    id: 'sport',
    names: {
      'ru': ['спорт', 'фитнес', 'тренаж', 'тренир'],
      'uk': ['спорт', 'фітнес', 'тренаж', 'тренув'],
      'en': ['sport', 'fitness', 'gym'],
      'de': ['sport', 'fitness'],
    },
    words: {
      'ru': [
        'спорт',
        'фитнес',
        'трениров',
        'абонемент',
        'бассейн',
        'тренер',
        'йог',
      ],
      'uk': [
        'спорт',
        'фітнес',
        'тренув',
        'абонемент',
        'басейн',
        'тренер',
        'йог',
      ],
      'en': [
        'gym',
        'fitness',
        'workout',
        'swimming',
        'yoga',
        'trainer',
        'sport',
      ],
      'de': ['sport', 'fitness', 'training', 'schwimmbad', 'yoga', 'trainer'],
    },
  ),
  CategoryTopic(
    id: 'beauty',
    names: {
      'ru': ['красот', 'салон', 'парикмах', 'космет', 'уход'],
      'uk': ['краса', 'салон', 'перукар', 'космет', 'догляд'],
      'en': ['beauty', 'salon', 'hair', 'cosmetic'],
      'de': ['schönheit', 'friseur', 'kosmetik', 'pflege'],
    },
    words: {
      'ru': ['парикмахер', 'маникюр', 'стрижк', 'косметик', 'барбер', 'салон'],
      'uk': ['перукар', 'манікюр', 'стрижк', 'косметик', 'барбер', 'салон'],
      'en': [
        'haircut',
        'hairdress',
        'manicure',
        'cosmetic',
        'makeup',
        'barber',
        'salon',
      ],
      'de': ['friseur', 'maniküre', 'kosmetik', 'haarschnitt', 'barbier'],
    },
  ),
  CategoryTopic(
    id: 'travel',
    names: {
      'ru': ['путешеств', 'отпуск', 'поездк', 'туризм'],
      'uk': ['подорож', 'відпустк', 'поїздк', 'туризм'],
      'en': ['travel', 'trip', 'trips', 'vacation', 'holiday'],
      'de': ['reise', 'urlaub'],
    },
    words: {
      'ru': [
        'путешеств',
        'отпуск',
        'отел',
        'гостиниц',
        'авиабилет',
        'хостел',
        'экскурси',
      ],
      'uk': ['подорож', 'відпустк', 'готел', 'авіаквит', 'хостел', 'екскурсі'],
      'en': [
        'hotel',
        'hostel',
        'flight',
        'vacation',
        'holiday',
        'excursion',
        'luggage',
      ],
      'de': [
        'hotel',
        'hostel',
        'urlaub',
        'flug',
        'ausflug',
        'reise',
        'unterkunft',
      ],
    },
    common: ['booking', 'airbnb'],
  ),
  CategoryTopic(
    id: 'home',
    names: {
      'ru': ['дом', 'ремонт', 'мебел'],
      'uk': ['дім', 'ремонт', 'мебл'],
      'en': ['home', 'repair', 'furniture', 'renovation'],
      'de': ['haushalt', 'möbel', 'reparatur', 'renovierung'],
    },
    words: {
      'ru': [
        'ремонт',
        'мебел',
        'посуд',
        'инструмент',
        'стройматериал',
        'сантехник',
      ],
      'uk': [
        'ремонт',
        'мебл',
        'посуд',
        'інструмент',
        'будматеріал',
        'сантехнік',
      ],
      'en': ['furniture', 'repair', 'renovation', 'plumber', 'tools', 'dishes'],
      'de': [
        'möbel',
        'reparatur',
        'renovierung',
        'werkzeug',
        'geschirr',
        'klempner',
      ],
    },
    common: ['ikea'],
  ),
  CategoryTopic(
    id: 'electronics',
    names: {
      'ru': ['техник', 'электрон', 'гаджет', 'компьютер'],
      'uk': ['технік', 'електрон', 'гаджет', 'компютер'],
      'en': ['electronic', 'gadget', 'tech', 'computer'],
      'de': ['elektronik', 'technik', 'computer'],
    },
    words: {
      'ru': ['техник', 'ноутбук', 'наушник', 'компьютер', 'зарядк', 'монитор'],
      'uk': ['технік', 'ноутбук', 'навушник', 'компютер', 'зарядк', 'монітор'],
      'en': [
        'laptop',
        'headphone',
        'charger',
        'computer',
        'monitor',
        'keyboard',
        'gadget',
      ],
      'de': [
        'laptop',
        'kopfhörer',
        'ladegerät',
        'computer',
        'monitor',
        'smartphone',
      ],
    },
  ),
  CategoryTopic(
    id: 'taxes',
    names: {
      'ru': ['налог', 'штраф', 'пошлин'],
      'uk': ['подат', 'штраф', 'мито'],
      'en': ['tax', 'taxes', 'fine', 'fines'],
      'de': ['steuer', 'bußgeld', 'strafe'],
    },
    words: {
      'ru': ['налог', 'штраф', 'пошлин', 'госпошлин'],
      'uk': ['подат', 'штраф', 'мито', 'держмито'],
      'en': ['tax', 'penalty', 'customs'],
      'de': ['steuer', 'strafzettel', 'bußgeld', 'zoll'],
    },
  ),
  CategoryTopic(
    id: 'insurance',
    names: {
      'ru': ['страхов'],
      'uk': ['страхов', 'страхув'],
      'en': ['insurance'],
      'de': ['versicherung'],
    },
    words: {
      'ru': ['страхов', 'полис'],
      'uk': ['страхов', 'страхув', 'поліс'],
      'en': ['insurance'],
      'de': ['versicherung'],
    },
  ),
  CategoryTopic(
    id: 'loans',
    names: {
      'ru': ['кредит', 'займ', 'рассроч', 'долг'],
      'uk': ['кредит', 'позик', 'розстроч', 'борг'],
      'en': ['loan', 'credit', 'debt'],
      'de': ['kredit', 'darlehen', 'schulden'],
    },
    words: {
      'ru': ['кредит', 'рассрочк', 'займ'],
      'uk': ['кредит', 'розстрочк', 'позик'],
      'en': ['loan', 'installment', 'instalment'],
      'de': ['kredit', 'darlehen', 'ratenzahlung'],
    },
  ),
  CategoryTopic(
    id: 'fees',
    names: {
      'ru': ['комисси', 'банк'],
      'uk': ['комісі', 'банк'],
      'en': ['fee', 'fees', 'bank', 'commission'],
      'de': ['gebühr', 'bank'],
    },
    words: {
      'ru': ['комисси'],
      'uk': ['комісі'],
      'en': ['fees', 'commission', 'overdraft'],
      'de': ['gebühr', 'kontoführung'],
    },
  ),
  CategoryTopic(
    id: 'habits',
    names: {
      'ru': ['сигарет', 'алкогол', 'табак', 'вредн', 'курен'],
      'uk': ['сигарет', 'цигарк', 'алкогол', 'тютюн', 'шкідлив'],
      'en': ['cigarette', 'alcohol', 'tobacco', 'smoking'],
      'de': ['zigarette', 'alkohol', 'tabak', 'rauchen'],
    },
    words: {
      'ru': ['сигарет', 'табак', 'вейп', 'пиво', 'вино', 'вина', 'алкогол'],
      'uk': [
        'цигарк',
        'сигарет',
        'тютюн',
        'вейп',
        'пиво',
        'вино',
        'вина',
        'алкогол',
      ],
      'en': ['cigarette', 'tobacco', 'vape', 'beer', 'wine', 'alcohol'],
      'de': ['zigarette', 'tabak', 'bier', 'wein', 'alkohol', 'schnaps'],
    },
  ),
  CategoryTopic(
    id: 'charity',
    names: {
      'ru': ['благотвор', 'донат', 'пожертв'],
      'uk': ['благодійн', 'донат', 'пожертв'],
      'en': ['charity', 'donat'],
      'de': ['spende', 'wohltätig'],
    },
    words: {
      'ru': ['донат', 'пожертв', 'благотвор'],
      'uk': ['донат', 'пожертв', 'благодійн'],
      'en': ['donat', 'charity'],
      'de': ['spende'],
    },
  ),
  CategoryTopic(
    id: 'delivery',
    names: {
      'ru': ['доставк'],
      'uk': ['доставк'],
      'en': ['delivery', 'takeaway'],
      'de': ['lieferung', 'lieferdienst', 'lieferessen'],
    },
    words: {
      'ru': ['доставк', 'пицц', 'суши'],
      'uk': ['доставк', 'піц', 'суші'],
      'en': ['delivery', 'takeaway', 'pizza', 'sushi'],
      'de': ['lieferung', 'lieferdienst', 'pizza', 'sushi'],
    },
    common: ['glovo', 'wolt'],
  ),
  CategoryTopic(
    id: 'crypto',
    names: {
      'ru': ['крипт', 'биткоин', 'биткойн'],
      'uk': ['крипт', 'біткоїн', 'біткойн'],
      'en': ['crypto', 'bitcoin'],
      'de': ['krypto', 'bitcoin'],
    },
    words: {
      'ru': ['крипт', 'биткоин', 'биткойн'],
      'uk': ['крипт', 'біткоїн', 'біткойн'],
      'en': ['crypto', 'bitcoin'],
      'de': ['krypto', 'bitcoin'],
    },
    common: ['btc', 'eth', 'usdt'],
  ),
  CategoryTopic(
    id: 'letting',
    names: {
      'ru': ['аренд', 'сдач'],
      'uk': ['оренд', 'здач'],
      'en': ['rent', 'rental', 'letting', 'tenant'],
      'de': ['miete', 'vermietung'],
    },
    words: {
      'ru': ['аренд', 'квартирант'],
      'uk': ['оренд', 'квартирант'],
      'en': ['rent', 'tenant', 'lodger'],
      'de': ['miete', 'untermiete'],
    },
  ),
  CategoryTopic(
    id: 'dividends',
    names: {
      'ru': ['дивиденд', 'инвест', 'облигац', 'акции'],
      'uk': ['дивіденд', 'інвест', 'облігац', 'акції'],
      'en': ['dividend', 'invest', 'bond', 'bonds', 'stocks'],
      'de': ['dividende', 'invest', 'anleihe', 'aktien'],
    },
    words: {
      'ru': ['дивиденд', 'купон', 'облигац', 'брокер'],
      'uk': ['дивіденд', 'купон', 'облігац', 'брокер'],
      'en': ['dividend', 'coupon', 'bonds', 'broker'],
      'de': ['dividende', 'kupon', 'anleihe', 'broker'],
    },
  ),
  CategoryTopic(
    id: 'cashback',
    names: {
      'ru': ['кэшбэк', 'кешбэк', 'кэшбек'],
      'uk': ['кешбек', 'кешбэк'],
      'en': ['cashback'],
      'de': ['cashback'],
    },
    words: {
      'ru': ['кэшбэк', 'кешбэк'],
      'uk': ['кешбек', 'кешбэк'],
      'en': [],
      'de': [],
    },
    common: ['cashback'],
  ),
  CategoryTopic(
    id: 'selling',
    names: {
      'ru': ['продаж'],
      'uk': ['продаж'],
      'en': ['selling', 'sale', 'sales'],
      'de': ['verkauf', 'flohmarkt'],
    },
    words: {
      'ru': ['авито', 'барахолк'],
      'uk': ['барахолк'],
      'en': ['marketplace'],
      'de': ['flohmarkt', 'kleinanzeigen'],
    },
    common: ['olx', 'vinted', 'ebay'],
  ),
  CategoryTopic(
    id: 'refunds',
    names: {
      'ru': ['возврат', 'возмещ'],
      'uk': ['повернен', 'відшкод'],
      'en': ['refund', 'reimburs'],
      'de': ['erstattung', 'rückerstattung', 'rückzahlung'],
    },
    words: {
      'ru': ['возврат', 'возмещ'],
      'uk': ['поверн', 'відшкод'],
      'en': ['refund', 'reimburs', 'compensat'],
      'de': ['rückerstattung', 'rückzahlung', 'erstattung'],
    },
  ),
  CategoryTopic(
    id: 'benefits',
    names: {
      'ru': ['пенси', 'пособи', 'стипенди', 'алимент'],
      'uk': ['пенсі', 'допомог', 'стипенді', 'алімент'],
      'en': ['pension', 'benefit', 'scholarship'],
      'de': ['rente', 'stipendium', 'kindergeld'],
    },
    words: {
      'ru': ['пенси', 'пособи', 'стипенди', 'алимент', 'субсиди'],
      'uk': ['пенсі', 'допомог', 'стипенді', 'алімент', 'субсиді'],
      'en': ['pension', 'benefit', 'scholarship', 'alimony', 'allowance'],
      'de': ['rente', 'stipendium', 'kindergeld', 'unterhalt', 'zuschuss'],
    },
  ),
  CategoryTopic(
    id: 'bonus',
    names: {
      'ru': ['преми', 'бонус'],
      'uk': ['премі', 'бонус'],
      'en': ['bonus'],
      'de': ['bonus', 'prämie'],
    },
    words: {
      'ru': ['преми', 'бонус'],
      'uk': ['премі', 'бонус'],
      'en': ['bonus', 'award'],
      'de': ['bonus', 'prämie', 'weihnachtsgeld'],
    },
  ),
];
