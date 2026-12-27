"""Numbers become the words a person says. No voice model is needed."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'packages/harness-overlay/voice'))
from spoken_numbers import ordinal, spoken_numbers, whole, year

ENGLISH = {
    'Bitcoin is about 49,334 US dollars, down about 1.05 percent.':
        'Bitcoin is about forty-nine thousand three hundred thirty-four US dollars, down about one point zero five percent.',
    'It costs $1,249.99 today.': 'It costs one thousand two hundred forty-nine dollars and ninety-nine cents today.',
    'It costs $1.': 'It costs one dollar.',
    'Only $0.05 more.': 'Only five cents more.',
    'Worth $3.2 billion.': 'Worth three point two billion dollars.',
    'Worth $5k, not 24 €.': 'Worth five thousand dollars, not twenty-four euros.',
    'Up 5% or -2.5%.': 'Up five percent or minus two point five percent.',
    'At 17:35, 9:05 and 08:00.': "At five thirty-five PM, nine oh five and eight o'clock.",
    'At 5:30 PM or 7am.': 'At five thirty PM or seven AM.',
    'On December 26, 2026.': 'On December twenty-sixth, twenty twenty-six.',
    'Due 2026-12-26.': 'Due December twenty-sixth, twenty twenty-six.',
    'In 1984 and 2005 and the 1990s.': 'In nineteen eighty-four and two thousand five and the nineteen nineties.',
    'The 1st, 2nd, 3rd, 12th and 21st.': 'The first, second, third, twelfth and twenty-first.',
    'Take 5-10 minutes.': 'Take five to ten minutes.',
    'It is -5°C and 20 km away.': 'It is minus five degrees Celsius and twenty kilometers away.',
    'HUB 1.10.65 uses Opus 5.6.': 'HUB one point ten point sixty-five uses Opus five point six.',
    'An RTX 4090 with 24GB.': 'An RTX four thousand ninety with twenty-four gigabytes.',
    'Call 0532 123 45 67.': 'Call zero five three two, one two three, four five, six seven.',
    'See https://a.example/12?b=3 for 2 more.': 'See https://a.example/12?b=3 for two more.',
    'There are 1,234,567 of them.': 'There are one million two hundred thirty-four thousand five hundred sixty-seven of them.',
    'Rated 4.5/5, about 3x faster.': 'Rated four point five out of five, about three times faster.',
    'No digits here.': 'No digits here.',
}
TURKISH = {
    'Bitcoin yaklaşık 49.334 ABD doları, günlük yüzde 1,05 düşüşte.':
        'Bitcoin yaklaşık kırk dokuz bin üç yüz otuz dört ABD doları, günlük yüzde bir virgül sıfır beş düşüşte.',
    'Fiyat bugün saat 17:35 İstanbul saatinden.': 'Fiyat bugün saat on yedi otuz beş İstanbul saatinden.',
    "Toplantı 17:35'te, sonra 18:00'de.": 'Toplantı on yedi otuz beşte, sonra on sekizde.',
    'Saat 09.05 oldu.': 'Saat dokuz sıfır beş oldu.',
    '1.250,50 ₺ tuttu.': 'bin iki yüz elli lira elli kuruş tuttu.',
    "₺100'e aldım, 24 € değil.": 'yüz liraya aldım, yirmi dört avro değil.',
    "$50'ı, ₺20'nin ve 5 €'luk": 'elli doları, yirmi liranın ve beş avroluk',
    "Saat 20:00'ye kadar, 6'ya değil.": 'Saat yirmiye kadar, altıya değil.',
    '3 TL ve 1,2 milyon USD.': 'üç lira ve bir virgül iki milyon dolar.',
    "%5 arttı, %12,5'i kaldı.": 'yüzde beş arttı, yüzde on iki virgül beşi kaldı.',
    '3. sırada, 4. değil.': 'üçüncü sırada, dördüncü değil.',
    "4'üncü ve 2'nci.": 'dördüncü ve ikinci.',
    '26 Aralık 2026': 'yirmi altı Aralık iki bin yirmi altı',
    "26.12.2026 günü, 1984'te": "yirmi altı Aralık iki bin yirmi altı günü, bin dokuz yüz seksen dörtte",
    '5-10 dakika sürer.': 'beş ila on dakika sürer.',
    'Maç 3-1 bitti.': 'Maç üç bir bitti.',
    'Hava -5°C, 20 km uzakta.': 'Hava eksi beş santigrat derece, yirmi kilometre uzakta.',
    "Rüzgâr 18 km/s, 90 km/h'yi geçmez.": 'Rüzgâr saatte on sekiz kilometre, saatte doksan kilometreyi geçmez.',
    'Opus 5.6 ve 1.000 kişi.': 'Opus beş nokta altı ve bin kişi.',
    '0532 123 45 67': 'sıfır beş üç iki, bir iki üç, dört beş, altı yedi',
    'Toplam 3.': 'Toplam üç.',
    '1.234.567 adet': 'bir milyon iki yüz otuz dört bin beş yüz altmış yedi adet',
}


class SpokenNumbers(unittest.TestCase):
    def test_english(self):
        for text, said in ENGLISH.items():
            with self.subTest(text):
                self.assertEqual(spoken_numbers(text, 'en'), said)

    def test_turkish(self):
        for text, said in TURKISH.items():
            with self.subTest(text):
                self.assertEqual(spoken_numbers(text, 'tr'), said)

    def test_no_digit_is_ever_left_or_raises(self):
        odd = ['4.5/5', '1.2.3.4', '1,2,3', '12:75', '99:99:99', '00:00', '10^6', '3x4', 'A4', 'H264', '3½', '1/2', '24/7',
               '007', '123456789012345678901234567890', '1..2', '5,', '5.', '-', '2026-13-45', '31.31.2026', '$', '%', '1-2-3',
               '1.000,5.0', '£1.5M', '$1,00', '10%-20%', '№5', '٣', '1e9', '0', '0.0', '000', '1,000th', '100th', "5's"]
        for lang in ('en', 'tr'):
            for text in odd + [*ENGLISH, *TURKISH]:
                with self.subTest(text=text, lang=lang):
                    said = spoken_numbers(text, lang)
                    self.assertTrue(said.strip())
                    if '://' not in text:
                        self.assertIsNone(re.search(r'[0-9]', said), said)

    def test_whole_numbers(self):
        self.assertEqual(whole(1001, 'tr'), 'bin bir')
        self.assertEqual(whole(1_001_000, 'tr'), 'bir milyon bin')
        self.assertEqual(whole(21_000, 'tr'), 'yirmi bir bin')
        self.assertEqual(whole(100, 'tr'), 'yüz')
        self.assertEqual(whole(1_000_010, 'en'), 'one million ten')
        self.assertEqual(ordinal(40, 'en'), 'fortieth')
        self.assertEqual(ordinal(105, 'en'), 'one hundred fifth')
        self.assertEqual([year(y, 'en') for y in (1900, 1906, 2000, 2010)],
                         ['nineteen hundred', 'nineteen oh six', 'two thousand', 'twenty ten'])


if __name__ == '__main__':
    unittest.main()
