"""Write numbers out as words before they are spoken, in English and Turkish.

The offline voice guesses at digits: English comes out garbled and Turkish hard
to understand. Prices, percentages, times, dates, ordinals, ranges and units
are turned into the words a person would say. The text on screen keeps digits.
"""
import re

_EN_SMALL = ('zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen '
             'fifteen sixteen seventeen eighteen nineteen').split()
_EN_TENS = 'x x twenty thirty forty fifty sixty seventy eighty ninety'.split()
_TR_SMALL = 'sıfır bir iki üç dört beş altı yedi sekiz dokuz'.split()
_TR_TENS = 'x on yirmi otuz kırk elli altmış yetmiş seksen doksan'.split()
_SCALES = {'en': ('', 'thousand', 'million', 'billion', 'trillion'),
           'tr': ('', 'bin', 'milyon', 'milyar', 'trilyon')}
_MONTHS = {'en': 'January February March April May June July August September October November December'.split(),
           'tr': 'Ocak Şubat Mart Nisan Mayıs Haziran Temmuz Ağustos Eylül Ekim Kasım Aralık'.split()}
_EN_ORDINALS = {'one': 'first', 'two': 'second', 'three': 'third', 'five': 'fifth', 'eight': 'eighth',
                'nine': 'ninth', 'twelve': 'twelfth'}
_TR_ORDINALS = {'sıfır': 'sıfırıncı', 'bir': 'birinci', 'iki': 'ikinci', 'üç': 'üçüncü', 'dört': 'dördüncü',
                'beş': 'beşinci', 'altı': 'altıncı', 'yedi': 'yedinci', 'sekiz': 'sekizinci', 'dokuz': 'dokuzuncu',
                'on': 'onuncu', 'yirmi': 'yirminci', 'otuz': 'otuzuncu', 'kırk': 'kırkıncı', 'elli': 'ellinci',
                'altmış': 'altmışıncı', 'yetmiş': 'yetmişinci', 'seksen': 'sekseninci', 'doksan': 'doksanıncı',
                'yüz': 'yüzüncü', 'bin': 'bininci', 'milyon': 'milyonuncu', 'milyar': 'milyarıncı',
                'trilyon': 'trilyonuncu'}
# Main unit (one, many) and its hundredth (one, many).
_MONEY = {'en': {'$': ('dollar', 'dollars', 'cent', 'cents'), '€': ('euro', 'euros', 'cent', 'cents'),
                 '£': ('pound', 'pounds', 'penny', 'pence'), '₺': ('lira', 'lira', 'kuruş', 'kuruş')},
          'tr': {'$': ('dolar', 'dolar', 'sent', 'sent'), '€': ('avro', 'avro', 'sent', 'sent'),
                 '£': ('sterlin', 'sterlin', 'peni', 'peni'), '₺': ('lira', 'lira', 'kuruş', 'kuruş')}}
_CODES = {'USD': '$', 'EUR': '€', 'GBP': '£', 'TRY': '₺', 'TL': '₺'}
_SHORT_SCALES = {'k': 1, 'K': 1, 'm': 2, 'M': 2, 'bn': 3, 'B': 3, 'T': 4}
_UNITS = {'en': {'°C': 'degrees Celsius', '°F': 'degrees Fahrenheit', '°': 'degrees', 'km/h': 'kilometers per hour',
                 'km': 'kilometers', 'cm': 'centimeters', 'mm': 'millimeters', 'm²': 'square meters', 'm': 'meters',
                 'kg': 'kilograms', 'g': 'grams', 'ml': 'milliliters', 'GB': 'gigabytes', 'MB': 'megabytes',
                 'KB': 'kilobytes', 'TB': 'terabytes', 'GHz': 'gigahertz', 'Hz': 'hertz', 'kWh': 'kilowatt hours',
                 'W': 'watts', 'ms': 'milliseconds', 'x': 'times'},
          'tr': {'°C': 'santigrat derece', '°F': 'fahrenhayt derece', '°': 'derece', 'km/h': 'saatte', 'km/s': 'saatte', 'km/sa': 'saatte',
                 'km': 'kilometre', 'cm': 'santimetre', 'mm': 'milimetre', 'm²': 'metrekare', 'm': 'metre',
                 'kg': 'kilogram', 'g': 'gram', 'gr': 'gram', 'ml': 'mililitre', 'GB': 'gigabayt', 'MB': 'megabayt',
                 'KB': 'kilobayt', 'TB': 'terabayt', 'GHz': 'gigahertz', 'Hz': 'hertz', 'kWh': 'kilovatsaat',
                 'W': 'vat', 'ms': 'milisaniye', 'dk': 'dakika', 'sn': 'saniye', 'x': 'kat'}}
_NUMBER = r'\d+(?:[.,]\d+)*'
_APOSTROPHE = "['’]"


def _below_thousand(value, lang):
    words = []
    if value >= 100:
        if lang == 'en':
            words += [_EN_SMALL[value // 100], 'hundred']
        else:
            words += ([] if value < 200 else [_TR_SMALL[value // 100]]) + ['yüz']
        value %= 100
    if lang == 'en':
        if value >= 20:
            words.append(_EN_TENS[value // 10] + ('-' + _EN_SMALL[value % 10] if value % 10 else ''))
        elif value:
            words.append(_EN_SMALL[value])
    else:
        if value >= 10:
            words.append(_TR_TENS[value // 10])
        if value % 10:
            words.append(_TR_SMALL[value % 10])
    return words


def whole(value, lang):
    """49334 -> forty-nine thousand three hundred thirty-four."""
    if value == 0:
        return 'zero' if lang == 'en' else 'sıfır'
    if value >= 10 ** 15:
        return digits(str(value), lang)
    groups = []
    while value:
        groups.append(value % 1000)
        value //= 1000
    words = []
    for place in range(len(groups) - 1, -1, -1):
        if not groups[place]:
            continue
        # Turkish says "bin", never "bir bin".
        if not (lang == 'tr' and place == 1 and groups[1] == 1):
            words += _below_thousand(groups[place], lang)
        if place:
            words.append(_SCALES[lang][place])
    return ' '.join(words)


def digits(text, lang):
    names = _EN_SMALL if lang == 'en' else _TR_SMALL
    return ' '.join(names[int(char)] for char in text if char.isdigit())


def ordinal(value, lang):
    head, _, last = whole(value, lang).rpartition(' ')
    if lang == 'tr':
        last = _TR_ORDINALS[last]
    else:
        front, dash, end = last.rpartition('-')
        end = _EN_ORDINALS.get(end) or (end[:-1] + 'ieth' if end.endswith('y') else end + 'th')
        last = front + dash + end
    return f'{head} {last}'.strip()


def year(value, lang):
    if lang == 'tr' or not 1100 <= value <= 2099 or 2000 <= value <= 2009 or value % 1000 == 0:
        return whole(value, lang)
    rest = value % 100
    tail = 'hundred' if rest == 0 else 'oh ' + _EN_SMALL[rest] if rest < 10 else whole(rest, lang)
    return f'{whole(value // 100, lang)} {tail}'


def parts(text, lang):
    """The whole number and its decimals, whichever way the marks were used.

    Returns None for something that is not one number, such as a version."""
    marks = re.sub(r'\d', '', text)
    if not marks:
        return text, ''
    pieces = re.split(r'[.,]', text)
    grouped = 1 <= len(pieces[0]) <= 3 and pieces[0] != '0'
    if len(set(marks)) == 2:
        # 1,234.56 or 1.234,56: the last mark is the decimal one.
        if marks.count(marks[-1]) > 1 or not grouped or any(len(p) != 3 for p in pieces[1:-1]):
            return None
        return ''.join(pieces[:-1]), pieces[-1]
    if len(marks) > 1:
        return (''.join(pieces), '') if grouped and all(len(p) == 3 for p in pieces[1:]) else None
    if marks == (',' if lang == 'en' else '.') and len(pieces[1]) == 3 and grouped:
        return ''.join(pieces), ''
    return pieces[0], pieces[1]


def number(text, lang):
    found = parts(text, lang)
    if found is None:
        point = ' point ' if lang == 'en' else ' nokta '
        return point.join(whole(int(piece), lang) for piece in re.split(r'[.,]', text))
    main, decimals = found
    if not decimals:
        if len(main) > 1 and main[0] == '0' or len(main) > 9 and main == text:
            return digits(main, lang)
        return whole(int(main), lang)
    if lang == 'en':
        return f'{whole(int(main), lang)} point {digits(decimals, lang)}'
    # "bir virgül sıfır beş", "iki virgül yirmi beş"
    zeros = len(decimals) - len(decimals.lstrip('0'))
    rest = decimals[zeros:]
    said = ['sıfır'] * zeros + ([whole(int(rest), lang)] if rest and len(rest) <= 3 else [digits(rest, lang)] if rest else [])
    mark = 'virgül' if ',' in text[-len(decimals) - 1:] else 'nokta'
    return f'{whole(int(main), lang)} {mark} {" ".join(said)}'


def _money(sign, text, scale, lang):
    one, many, cent, cents = _MONEY[lang][sign]
    found = parts(text, lang)
    if scale:
        return f'{number(text, lang)} {scale} {many}'
    if found is None:
        return f'{number(text, lang)} {many}'
    main, decimals = found
    if len(decimals) not in (0, 2):
        return f'{number(text, lang)} {many}'
    said = f'{whole(int(main), lang)} {one if int(main) == 1 else many}'
    if not decimals or int(decimals) == 0:
        return said
    small = f'{whole(int(decimals), lang)} {cent if int(decimals) == 1 else cents}'
    if int(main) == 0:
        return small
    return f'{said} and {small}' if lang == 'en' else f'{said} {small}'


def _clock(hour, minute, lang, half=''):
    if lang == 'tr':
        return whole(hour, lang) + (' sıfır ' + _TR_SMALL[minute] if 0 < minute < 10 else ' ' + whole(minute, lang) if minute else '')
    half = half.replace('.', '').upper()
    if not half and (hour >= 13 or hour == 0):
        half = 'PM' if hour else 'AM'
    hour = hour % 12 or 12
    tail = f' oh {_EN_SMALL[minute]}' if 0 < minute < 10 else ' ' + whole(minute, lang) if minute else '' if half else " o'clock"
    return whole(hour, lang) + tail + (f' {half}' if half else '')


def _date(day, month, full_year, lang):
    name = _MONTHS[lang][month - 1]
    if lang == 'tr':
        return f'{whole(day, lang)} {name} {year(full_year, lang)}'
    return f'{name} {ordinal(day, lang)}, {year(full_year, lang)}'


def _joined(said, suffix):
    """17:35'te -> otuz beşte; 4'üncü -> dördüncü; ₺100'e -> yüz liraya.

    The ending was written for the sign, so fit its vowels to the word."""
    vowels = 'aeıioöuü'
    if suffix[0] in vowels:
        if said.endswith('dört'):
            said = said[:-1] + 'd'
        elif said[-1] in vowels:
            suffix = ('n' if re.match('[ıiuü]n', suffix) else 'y') + suffix
    last = next((char for char in reversed(said.lower()) if char in vowels), 'e')
    ending = ''
    for char in suffix:
        if char in 'ae':
            char = 'a' if last in 'aıou' else 'e'
        elif char in 'ıiuü':
            char = {'a': 'ı', 'ı': 'ı', 'e': 'i', 'i': 'i', 'o': 'u', 'u': 'u', 'ö': 'ü', 'ü': 'ü'}[last]
        if char in vowels:
            last = char
        ending += char
    return said + ending


def spoken_numbers(text, lang):
    """The same sentence with every number written as it is said."""
    if lang not in ('en', 'tr') or not re.search(r'\d', text):
        return text
    # Addresses are not sentences; leave each one whole.
    pieces = re.split(r'(\S*(?:://|www\.|@)\S*)', text)
    return ''.join(piece if index % 2 else _spoken(piece, lang) for index, piece in enumerate(pieces))


def _spoken(text, lang):
    en = lang == 'en'
    suffix = r"(?:" + _APOSTROPHE + r"([a-zçğıöşü]+))?"

    def swap(pattern, say, flags=0):
        nonlocal text
        text = re.sub(pattern, lambda m: value if (value := say(m)) is not None else m.group(0), text, flags=flags)

    def with_suffix(said, ending):
        return said if not ending else _joined(said, ending) if not en else f"{said}'{ending}"

    text = re.sub(r'(?<=\d)[\u00a0\u202f](?=\d{3}\b)', '.' if not en else ',', text)
    text = re.sub(r'[\u2013\u2212](?=\d)', '-', text)

    # Dates written with digits only.
    def date(day, month, full_year):
        return _date(day, month, full_year, lang) if 1 <= day <= 31 and 1 <= month <= 12 else None
    swap(r'(?<![\d.,/-])(\d{4})-(\d{2})-(\d{2})(?![\d-])', lambda m: date(int(m[3]), int(m[2]), int(m[1])))

    def dotted(m):
        first, second = int(m[1]), int(m[3])
        # American order only where English writes it with slashes.
        if en and m[2] == '/' and first <= 12:
            first, second = second, first
        return date(first, second, int(m[4]))
    swap(r'(?<![\d.,/-])(\d{1,2})([./])(\d{1,2})\2(\d{4})(?!\d)', dotted)

    # Times.
    def time(m, half=''):
        hour, minute = int(m[1]), int(m[2])
        return _clock(hour, minute, lang, half) if hour < 24 and minute < 60 else None
    if en:
        swap(r'(?<![\d:.,])(\d{1,2}):(\d{2})(?::\d{2})?(?:\s?([AaPp]\.?[Mm]\b\.?))?(?![\d:])', lambda m: time(m, m[3] or ''))
        swap(r'(?<![\d:.,])(\d{1,2})\s?([AaPp][Mm])\b', lambda m: f'{whole(int(m[1]), lang)} {m[2].upper()}')
    else:
        def turkish_time(m):
            said = time(m)
            return said and with_suffix(said, m[3])
        swap(r"(?<![\d:.,])(\d{1,2}):(\d{2})(?::\d{2})?" + suffix + r'(?![\d:])', turkish_time)
        swap(r"(?<=[Ss]aat )(\d{1,2})\.(\d{2})" + suffix + r'(?![\d.])', turkish_time)

    # Money, before or after the number.
    scales = r'(million|billion|trillion|thousand|milyon|milyar|trilyon|bin)'
    def scale_word(word, short):
        return word or (_SCALES[lang][_SHORT_SCALES[short]] if short else '')
    swap(r'([$€£₺])\s?(' + _NUMBER + r')(?:\s' + scales + r'\b|(bn|[kKmMBT])\b)?' + suffix,
         lambda m: with_suffix(_money(m[1], m[2], scale_word(m[3], m[4]), lang), m[5]))
    swap(r'(?<![\w.,])(' + _NUMBER + r')(?:\s' + scales + r'\b|(bn|[kKmMBT])(?=\s?[$€£₺]))?\s?([$€£₺]|(?:USD|EUR|GBP|TRY|TL)\b)' + suffix,
         lambda m: with_suffix(_money(_CODES.get(m[4], m[4]), m[1], scale_word(m[2], m[3]), lang), m[5]))

    # Percentages and what stands before a number.
    percent = (lambda said: f'{said} percent') if en else (lambda said: f'yüzde {said}')
    minus = 'minus ' if en else 'eksi '
    text = re.sub(r'(?:(?<=\s)|(?<=\()|^)-(?=%?\d)', minus, text)
    text = re.sub(r'(?:(?<=\s)|(?<=\()|^)\+(?=%?\d)', 'plus ' if en else 'artı ', text)
    span = r'(?:' + _NUMBER + r'-)?' + _NUMBER
    def several(value):
        return ' '.join(_range(value.split('-'), lang))
    swap(r'%\s?(' + span + r')' + suffix, lambda m: with_suffix(percent(several(m[1])), m[2]))
    swap(r'(?<![\w.,-])(' + span + r')\s?%' + suffix, lambda m: with_suffix(percent(several(m[1])), m[2]))
    swap(r'(?:#|\bNo\.?\s?)(\d+)\b', lambda m: ('number ' if en else 'numara ') + whole(int(m[1]), lang))

    # Units.
    units = _UNITS[lang]
    def unit(m):
        said, name = several(m[1]), units[m[2]]
        if en and m[1] == '1':
            name = {'degrees Celsius': 'degree Celsius', 'degrees Fahrenheit': 'degree Fahrenheit', 'hertz': 'hertz',
                    'gigahertz': 'gigahertz', 'kilometers per hour': 'kilometer per hour', 'times': 'time'}.get(name, name[:-1])
        said = f'saatte {said} kilometre' if name == 'saatte' else f'{said} {name}'
        return with_suffix(said, m[3])
    swap(r'(?<![\w.,-])(' + span + r')\s?(' + '|'.join(sorted(map(re.escape, units), key=len, reverse=True)) + r')(?![\w²/])' + suffix, unit)

    # Ordinals and days of a month.
    months = '|'.join(_MONTHS[lang])
    if en:
        swap(r'\b(\d{1,3}(?:,\d{3})*)(?:st|nd|rd|th)\b', lambda m: ordinal(int(m[1].replace(',', '')), lang))
        swap(r'\b(' + months + r') (\d{1,2})\b(?![\d:.,]*\d)', lambda m: f'{m[1]} {ordinal(int(m[2]), lang)}' if 1 <= int(m[2]) <= 31 else None)
    else:
        # "3. sırada" is third; "3." at the end of a sentence is three.
        swap(r"(?<![\w.,-])(\d{1,4})\.(?= [a-zçğıöşü])", lambda m: ordinal(int(m[1]), lang))

    # Phone numbers and other long codes, one group at a time.
    swap(r'(?<![\w.,])(?:\+|plus |artı )?\d{1,4}(?:[ -]\(?\d{2,4}\)?){3,}(?!\d)',
         lambda m: ', '.join(digits(group, lang) for group in re.findall(r'\d+', m[0])))
    text = re.sub(r'\b24/7\b', 'twenty-four seven' if en else 'yedi gün yirmi dört saat', text)
    swap(r'(?<![\w/.,])1/2(?![\w/])', lambda m: 'half' if en else 'yarım')
    swap(r'(?<![\w/.,])(\d{1,4}(?:[.,]\d+)?)/(\d{1,4})(?![\w/])',
         lambda m: f'{number(m[1], lang)} {"out of" if en else "bölü"} {whole(int(m[2]), lang)}')

    # Ranges, years and everything else.
    swap(r'(?<![\w.,-])(' + _NUMBER + r')-(' + _NUMBER + r')(?![\w-])', lambda m: ' '.join(_range([m[1], m[2]], lang)))
    if en:
        swap(r'(?<![\w.,-])((?:19|20)\d{2})s\b', lambda m: _plural(year(int(m[1]), lang)))
        swap(r'(?<![\w.,-])(\d0)s\b', lambda m: _plural(whole(int(m[1]), lang)))
    # A letter and a number belong together but are said apart: A4, RTX4090.
    text = re.sub(r'(?<=[^\W\d_])(?=\d)|(?<=\d)(?=[^\W\d_])', ' ', text)
    swap(r'(' + _NUMBER + r')' + suffix, lambda m: with_suffix(_plain(m[1], lang), m[2]))
    return text


def _plural(said):
    return said[:-1] + 'ies' if said.endswith('y') else said + 's'


def _plain(text, lang):
    return year(int(text), lang) if re.fullmatch(r'(?:19|20)\d{2}', text) else number(text, lang)


def _range(values, lang):
    if len(values) == 1:
        return [number(values[0], lang)]
    first, second = values
    low, high = (parts(value, lang) for value in values)
    rising = low and high and float('.'.join(low) if low[1] else low[0]) < float('.'.join(high) if high[1] else high[0])
    said = [_plain(first, lang), _plain(second, lang)]
    # A result such as 3-1 is not a range.
    return [said[0], 'to' if lang == 'en' else 'ila', said[1]] if rising or lang == 'en' else said
