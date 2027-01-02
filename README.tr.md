<p align="center">
  <img src="docs/assets/hub-banner.svg" alt="HUB: kendi bilgisayarında, sana ait bir asistan" width="1000">
</p>

<p align="center"><strong>Kendi Windows bilgisayarında ve iPhone'unda yaşayan kişisel bir asistan.</strong><br>
Onunla konuş, ona bir şeyler göster, bilgisayarda işini yaptır; senin için önemli olanı hatırlasın.</p>

<p align="center">
  <a href="#başla">Başla</a> &nbsp;·&nbsp;
  <a href="docs/README.md">Belgeler</a> &nbsp;·&nbsp;
  <a href="CHANGELOG.md">Yenilikler</a> &nbsp;·&nbsp;
  <a href="README.md">English</a> &nbsp;·&nbsp;
  <a href="https://github.com/mbaykam/HUB/issues">Sorun bildir</a>
</p>

<table>
  <tr>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-home.webp" alt="Borsa, sıradaki etkinlik, yapılacaklar, model kullanımı ve süren işle ana sayfa" width="260"><br>
      <strong>Ana sayfa</strong><br>
      <sub>Günün tek bakışta. Asistandan bir kutu eklemesini, değiştirmesini ya da kaldırmasını iste.</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-camera.webp" alt="Bir modemin üzerine etiketler ve bir yol çizilmiş canlı kamera görüşmesi" width="260"><br>
      <strong>Canlı kamera</strong><br>
      <sub>Kamerayı bir şeye tut. Asistan neyi kastettiğini görüntünün üzerinde işaretlesin.</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-brain.webp" alt="Bulunan notları ve bağlı oldukları notları gösteren bir Brain araması" width="260"><br>
      <strong>Brain</strong><br>
      <sub>Notlarında ve sohbetlerinde ara, bir fikirden bağlı olduğu diğerine geç.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-pc.webp" alt="Sesli görüşme sırasında, asistan tıklayıp yazarken bilgisayarın ekranı iPhone'da" width="260"><br>
      <strong>Bilgisayarın</strong><br>
      <sub>Konuşurken asistanın bilgisayarda çalışmasını izle ya da kontrolü kendin al.</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-projects.webp" alt="Bir proje sohbeti: biten işin kartı, sonucu ve hazırladığı küçük uygulama" width="260"><br>
      <strong>Projeler</strong><br>
      <sub>Büyük işler kendi sohbetinde yürür, sonuçları ana sohbete döner.</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-3d.webp" alt="Kapağı ayrılmış 3D bir kutu ve ölçüleri için sürgüler" width="260"><br>
      <strong>3D nesneler</strong><br>
      <sub>Bir parçayı tarif et, ölçülerini değiştir, parçalarına ayır ve baskı için dışa aktar.</sub>
    </td>
  </tr>
</table>

<p align="center"><sub>Görüntüler iPhone simülatöründen, uydurma verilerle.</sub></p>

## Neler yapar?

- **Konuşur.** Türkçe ve İngilizce sesli görüşme; söylediklerin konuşurken ekranda belirir. Asistan görüşmede de sohbetteki araçların aynısını kullanır.
- **Hatırlar.** Notlar, sohbetler ve dosyalar bilgisayarındaki bir klasörde birbirine bağlı Markdown notlarına dönüşür. Bu klasörü Obsidian ile de açabilirsin. Özgün sohbetlerin asla değiştirilmez.
- **Bilgisayarda çalışır.** Program açar, tıklar, yazar, dosyalarla uğraşır. Silmeden, paylaşmadan, göndermeden ya da satın almadan önce sorması istenir.
- **Gösterir.** Rotalı bir harita, grafik, gerçek oranlı karşılaştırma ya da resimli adımlar, sözden daha iyi anlattığında cevabın yanında çıkar.
- **Araştırır.** Arar, sayfaları okur ve söylediklerini okuduklarıyla karşılaştırır. Okuduğu sayfayı canlı açabilirsin.
- **Planlar.** Takvim, doğum günleri, hatırlatmalar ve yapılacaklar. Zamanlanmış görevler kendiliğinden çalışır.
- **Saklar.** Yazarak, konuşarak ya da çizerek not al. Dosyalar, kayıtlar ve belgeler içeriklerine göre aranabilir.
- **Beceri kazanır.** Tekrar gelebilecek bir işten sonra nasıl yapıldığını kaydeder, sana söyler ve geri almana izin verir.
- **Modeli sen seçersin.** Bir mod, kendi talimatları olan bir modeldir; örneğin biri akıllı, biri hızlı. Her sohbette istediğini seç.
- **Yedekler.** HUB verilerini günde bir kez kopyalar. Yalnızca sende duran bir kodla kilitlenmiş ikinci bir kopya iCloud'una gidebilir.

## Başla

**Gerekenler:** açık kalan bir Windows bilgisayar ve en az bir model sağlayıcısında
hesap ya da bilgisayarında çalışan bir model.

1. **[Windows için HUB'ı indir](https://github.com/mbaykam/HUB/releases/latest)** ve kur.
2. Ayarlar'dan bir model bağla.
3. Ses, hafıza ve telefondan erişim için [kurulum rehberini](docs/setup.md) izle.

HUB, geliştiricisinin kendi günlük kullanımı için yapıldı ve olduğu gibi paylaşılıyor.
Temel sohbet 2. adımdan sonra çalışır. Ses, hafıza ve telefondan erişim elle ek kurulum ister.
Belgeler İngilizcedir.

**iPhone uygulaması App Store'da yok.** Kaynağı [`mobile/`](mobile/README.md) klasöründe;
kendi Apple geliştirici hesabınla derleyebilirsin. Uygulama olmadan, HUB ile gelen eski
web uygulamasını kullanabilirsin. Yeni özellikler iPhone uygulamasına ekleniyor.

<details>
<summary><strong>Kaynak kodundan çalıştır</strong></summary>

[Node.js 24+](https://nodejs.org/), Git ve pnpm **11.7.0** kur, sonra:

```sh
git clone --recurse-submodules https://github.com/mbaykam/HUB.git
cd HUB
pnpm install --frozen-lockfile
pnpm run harness:stage
pnpm start
```

</details>

## Verilerin

Sohbetler, notlar, dosyalar ve hafıza kendi bilgisayarında durur. Bazı şeyler zorunlu olarak dışarı çıkar:

- Yazdıkların ve araçların bulduğu sonuçlar, seçtiğin model sağlayıcısına gider.
- Konuşma tanıma için Soniox'u seçersen görüşme sesi ve asistanın söylediği sözler Soniox'a gider. Tanıma bilgisayarında da çalışabilir.
- Web aramaları ve sayfalar ilgili sitelere gider.

HUB'ına giriş yapabilen biri onun üzerinden bilgisayarını kullanabilir; bu yüzden adresini
bir girişin arkasında tut. Ayrıntılar: [Güvenlik ve özel veri](SECURITY.md).

## Bilmen gerekenler

- Görüşmeler, hatırlatmalar ve zamanlanmış işler için bilgisayar açık kalmalı.
- Windows izin ekranları yalnızca bilgisayarın başında yanıtlanabilir.
- Yanıtların hızı ve kalitesi seçtiğin modele bağlıdır.
- Yalnızca Windows sürümü yayımlanıyor ve deneniyor. Mac ya da Linux için indirme yok.

## Emeği geçenler

Geliştiren ve bakımını yapan: **[Mete Baykam](https://github.com/mbaykam)**. HUB, lencx'in
[Minke](https://github.com/lencx/Minke) projesinden doğdu ve
[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) üzerinde çalışır; ses tarafı
[Pipecat](https://github.com/pipecat-ai/pipecat) ile kuruldu. [Tüm kaynaklar](docs/sources.md) ·
[Katkıda bulunanlar](https://github.com/mbaykam/HUB/graphs/contributors)

[Apache 2.0](LICENSE) lisanslıdır. Diğer bileşenler ve modeller kendi lisanslarını korur:
[NOTICE](NOTICE) ve [lisans bildirimleri](resources/licenses/).
