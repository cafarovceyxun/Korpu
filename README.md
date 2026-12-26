# Körpü

macOS üçün sadə VLESS VPN tətbiqi. Swift və SwiftUI ilə yazılıb, bağlantını [Xray-core](https://github.com/XTLS/Xray-core) qurur. İnterfeys azərbaycancadır.

*A small VLESS client for macOS, written in Swift. The interface is in Azerbaijani. [English summary](#english)*

![Körpü qoşulub](docs/connected.png)

Körpü-nün öz serveri yoxdur: sizə öz VLESS serverinizin linki və ya QR kodu lazımdır.

## Nə edir

- **İki rejim.** «Brauzer və proqramlar» sistem proksisi ilə işləyir. «Bütün trafik» Terminal və oyunlar daxil hər şeyi VPN-dən keçirir.
- **Özü bərpa olunur.** Bağlantı qırılsa yenidən qoşulur, server cavab verməsə növbətisinə keçir.
- **VPN-siz saytlar.** Bank kimi saytları siyahıya yazırsınız, onlar birbaşa açılır.
- **Domeni bir addımla dəyişir.** Ünvan, SNI və Host bütün serverlərdə birlikdə yenilənir.
- **Canlı məlumat.** Sürət qrafiki, gecikmə, görünən IP və jurnal.

Dəstəklənir: VLESS + TLS, WebSocket və XHTTP. Reality, gRPC və digər protokollar yoxdur.

## Quraşdırma

macOS 14 və ya yenisi, Apple Silicon (M1+) lazımdır.

1. [Releases](../../releases) səhifəsindən DMG-ni endirin.
2. Körpü-nü Applications qovluğuna atın və açın.
3. **Server əlavə et** basın, `vless://` linkini yapışdırın və ya QR şəklini seçin.
4. **Qoş** basın.

«Bütün trafik» rejimi ilk dəfə Sistem Ayarlarında icazə istəyir.

## Mənbədən qurmaq

Xcode lazımdır.

```bash
./build.sh install
```

Skript Xray-i rəsmi buraxılışdan endirir, SHA-256 cəmini yoxlayır, testləri işlədir və tətbiqi qurur. Apple sertifikatınız yoxdursa tətbiq yenə işləyir, amma «Bütün trafik» rejimi olmur: sistem xidməti yalnız eyni komandanın imzaladığı proqramı qəbul edir.

## Təhlükəsizlik

- Server açarları Keychain-də saxlanır. Xray-ə fayl kimi yox, birbaşa prosesin girişinə verilir və jurnaldan silinir.
- Root ilə işləyən hissə (`Helper/`) kiçikdir: yalnız server profilini qəbul edir, konfiqurasiyanı özü qurur, qoşulan proqramın və Xray-in imzasını yoxlayır.
- Tətbiq heç bir statistika göndərmir. Bağlantını yoxlamaq üçün `gstatic.com`, görünən IP üçün `cloudflare.com` ünvanına sorğu gedir.

Bilinən məhdudiyyətlər:

- «Bütün trafik» rejimində bağlantı qırılsa, bərpa olunana qədər bir neçə saniyə internet VPN-siz gedə bilər.
- Bu rejimdə DNS `1.1.1.1` və `8.8.8.8` olur. Tətbiq çöksə, əvvəlki DNS növbəti açılışda qayıdır.
- IPv6 VPN-dən keçmir, bağlanır.

## Quruluş

| Qovluq | Nə var |
|---|---|
| `App/` | interfeys, bağlantı məntiqi, sistem proksisi və DNS |
| `Helper/` | «Bütün trafik» üçün root xidməti |
| `Shared/` | link oxunması, Xray konfiqurasiyası və prosesi |
| `Tests/` | hər qurmada işləyən testlər |

## English

Körpü ("bridge") is a native macOS menu bar and window client for VLESS over TLS with WebSocket or XHTTP. It offers a system-proxy mode and an all-traffic (TUN) mode, reconnects by itself, fails over between servers, and keeps credentials in the Keychain. You need your own server. Requires macOS 14+ on Apple Silicon. Build with `./build.sh install`; all-traffic mode needs a build signed with an Apple certificate.

## Lisenziya

Körpü [GPL-3.0](LICENSE) ilə paylaşılır. DMG-nin içindəki Xray-core ayrıca proqramdır, [MPL-2.0](https://github.com/XTLS/Xray-core/blob/v26.9.9/LICENSE) lisenziyalıdır, dəyişdirilməyib; mənbə kodu: [XTLS/Xray-core v26.9.9](https://github.com/XTLS/Xray-core/tree/v26.9.9).
