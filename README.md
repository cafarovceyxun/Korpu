# Körpü

macOS, iOS və Android üçün sadə VLESS VPN tətbiqi. Bağlantını [Xray-core](https://github.com/XTLS/Xray-core) qurur. İnterfeys azərbaycancadır.

*A small VLESS client for macOS, iOS and Android. The interface is in Azerbaijani. [English summary](#english)*

Sayt və digər layihələr: [cafarovceyxun.com](https://cafarovceyxun.com)

![Körpü qoşulub](docs/connected.png)

Körpü-nün öz serveri yoxdur: sizə öz VLESS serverinizin linki və ya QR kodu lazımdır.

## Nə edir

- **İki rejim.** «Brauzer və proqramlar» sistem proksisi ilə işləyir. «Bütün trafik» Terminal və oyunlar daxil hər şeyi VPN-dən keçirir.
- **Özü bərpa olunur.** Bağlantı qırılsa yenidən qoşulur, server cavab verməsə növbətisinə keçir.
- **Bloklanmaya davamlıdır.** Əvvəl domeni gizlədən yolu (ECH) sınayır, alınmasa adi və ya parçalanmış yola özü keçir. Serverin ünvanını şifrəli DNS ilə tapır. Ayar lazım deyil.
- **VPN-siz saytlar.** Bank kimi saytları siyahıya yazırsınız, onlar birbaşa açılır.
- **Domeni bir addımla dəyişir.** Ünvan, SNI və Host bütün serverlərdə birlikdə yenilənir.
- **Canlı məlumat.** Sürət qrafiki, gecikmə, görünən IP və jurnal.

Dəstəklənir: VLESS + TLS (WebSocket və XHTTP) və VLESS + Reality (TCP, `xtls-rprx-vision`). gRPC və digər protokollar yoxdur.

## Quraşdırma

macOS 14 və ya yenisi, Apple Silicon (M1+) lazımdır.

1. [Releases](../../releases) səhifəsindən DMG-ni endirin.
2. Körpü-nü Applications qovluğuna atın və açın.
3. **Server əlavə et** basın, `vless://` linkini yapışdırın və ya QR şəklini seçin.
4. **Qoş** basın.

«Bütün trafik» rejimi ilk dəfə Sistem Ayarlarında icazə istəyir.

## Bloklanan şəbəkələr

Yollar bir-birinin ardınca başlayır və ilk işləyən seçilir. Hansının işlədiyi jurnalda yazılır.

| Yol | Nə edir | Harada kömək edir |
|---|---|---|
| 1. ECH | yolda yalnız `cloudflare-ech.com` görünür | domen adla bloklananda; server Cloudflare arxasında olmalıdır |
| 2. Adi | Chrome kimi görünən TLS, domen açıqdır | ECH-in özü bağlı olanda |
| 3. Parçalama | domen heç bir hissədə bütöv olmur | sadə filtrlərdə; trafiki yığıb oxuyan filtrlərə kömək etmir |

ECH-ə 2,5 saniyə üstünlük verilir ki, işlədiyi yerdə domen heç vaxt görünməsin.

ECH açarı DNS-dən yox, serverin özündən alınır, ona görə DNS-i bağlayan şəbəkədə də işləyir. Cloudflare-in özü bağlıdırsa, Reality serverini ehtiyat kimi əlavə edin: o, Cloudflare-siz, birbaşa qoşulur. Serverdə mümkündürsə XHTTP işlədin: WebSocket-dən az seçilir.

## Mənbədən qurmaq

Xcode lazımdır. Skript kiçik köməkçini (`korpu-dns`) yığmaq üçün Go-nu `Vendor/` qovluğuna özü endirir.

```bash
./build.sh install
```

Skript Xray-i rəsmi buraxılışdan endirir, SHA-256 cəmini yoxlayır, testləri işlədir və tətbiqi qurur. Apple sertifikatınız yoxdursa tətbiq yenə işləyir, amma «Bütün trafik» rejimi olmur: sistem xidməti yalnız eyni komandanın imzaladığı proqramı qəbul edir.

## iOS və Android

Telefonda bütün trafik VPN-dən keçir. Server linklə, QR kodu skan etməklə və ya şəkildən əlavə olunur. Ehtiyat serverə keçid, bərpa, VPN-siz saytlar, domen dəyişmə və jurnal Mac-dakı kimidir.

Hər iki tətbiq bir mühərriki (`Engine/`, Go) işlədir. Əvvəlcə onu yığın: Go lazım olsa özü `Vendor/` qovluğuna endirilir.

```bash
Engine/build.sh
```

**iOS 17+.** `iOS/Korpu.xcodeproj` faylını Xcode-da açıb iPhone-a qurun. VPN simulyatorda işləmir. «Network Extension» icazəsi üçün ödənişli Apple Developer hesabı lazımdır; öz hesabınızla qurursunuzsa, komandanı, bundle identifikatorlarını və App Group adını dəyişin.

**Android 9+.** Bildiriş panelinə qoşma düyməsi əlavə etmək olur (Ayarlar). Qurmaq üçün Android Studio (SDK 37, NDK) lazımdır.

```bash
cd Android && ./gradlew installDebug
```

Mühərrikin testləri əsl Xray serveri qaldırıb tunelin içindən sorğu göndərir:

```bash
Engine/build.sh test
```

## Təhlükəsizlik

- Server açarları Keychain-də saxlanır. Xray-ə fayl kimi yox, birbaşa prosesin girişinə verilir və jurnaldan silinir.
- Root ilə işləyən hissə (`Helper/`) kiçikdir: yalnız server profilini qəbul edir, konfiqurasiyanı özü qurur, qoşulan proqramın və Xray-in imzasını yoxlayır.
- iOS-da serverlər Keychain-də, Android-də Keystore açarı ilə şifrələnmiş faylda saxlanır. Telefonda heç bir lokal port açılmır.
- Tətbiq heç bir statistika göndərmir. Bağlantını yoxlamaq üçün `gstatic.com`, görünən IP üçün `cloudflare.com` ünvanına, serverin ünvanını tapmaq üçün Cloudflare DNS-ə sorğu gedir.

Mac-da bilinən məhdudiyyətlər (telefonda bərpa vaxtı tunel açıq qalır, trafik kənara çıxmır):

- «Bütün trafik» rejimində bağlantı qırılsa, bərpa olunana qədər bir neçə saniyə internet VPN-siz gedə bilər.
- Bu rejimdə DNS `1.1.1.1` və `8.8.8.8` olur. Tətbiq çöksə, əvvəlki DNS növbəti açılışda qayıdır.
- IPv6 VPN-dən keçmir, bağlanır.

## Quruluş

| Qovluq | Nə var |
|---|---|
| `App/` | Mac interfeysi, bağlantı məntiqi, sistem proksisi və DNS |
| `Helper/` | «Bütün trafik» üçün root xidməti |
| `Shared/` | link oxunması, Xray konfiqurasiyası və prosesi |
| `Tests/` | hər Mac qurmasında işləyən testlər |
| `Engine/` | telefon mühərriki: Xray, server seçimi, nəzarət və bərpa |
| `iOS/` | iOS tətbiqi və VPN genişlənməsi; `App/` və `Shared/`-in bir hissəsini işlədir |
| `Android/` | Android tətbiqi (Kotlin, Compose) |

## English

Körpü ("bridge") is a native macOS menu bar and window client for VLESS over TLS with WebSocket or XHTTP. It offers a system-proxy mode and an all-traffic (TUN) mode, reconnects by itself, fails over between servers, falls back to ECH or TLS fragmentation when the server's domain is blocked, and keeps credentials in the Keychain. You need your own server. Requires macOS 14+ on Apple Silicon. Build with `./build.sh install`; all-traffic mode needs a build signed with an Apple certificate.

The iOS (17+) and Android (9+) apps share one Go engine in `Engine/`, which embeds Xray-core and handles failover and reconnection. Build it with `Engine/build.sh`, then open `iOS/Korpu.xcodeproj` or run `./gradlew installDebug` in `Android/`.

## Lisenziya

Körpü [GPL-3.0](LICENSE) ilə paylaşılır. DMG-nin və telefon tətbiqlərinin içindəki Xray-core ayrıca proqramdır, [MPL-2.0](https://github.com/XTLS/Xray-core/blob/v26.9.9/LICENSE) lisenziyalıdır, dəyişdirilməyib; mənbə kodu: [XTLS/Xray-core v26.9.9](https://github.com/XTLS/Xray-core/tree/v26.9.9).
