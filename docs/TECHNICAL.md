# مستندات فنی IP Kill Switch نسخه 3.5.0

این سند تغییرات فنی نسخه‌ی 3.5.0 نسبت به 3.4.3 را توضیح می‌دهد: چه مشکلی بود، چه چیزی عوض شد و چرا.
مبنای کار دقیقاً 3.4.3 است. هیچ قابلیتی حذف نشده: Service Blocker، Threat Monitor، Strict VPN-Only، Smart Auto-Restore، Touch ID، ویجت و بقیه همان‌طور کار می‌کنند. فقط لایه‌ی فایروال و تصمیم‌گیری کیل سوییچ سخت‌تر شده است.

هدف: **هیچ نشتی از IP واقعی** و **هیچ اجرای بی‌دلیل کیل سوییچ**.

---

## ۱. خلاصه

| موضوع | 3.4.3 | 3.5.0 |
|---|---|---|
| دسترسی root بدون رمز | `NOPASSWD: /sbin/pfctl` با هر آرگومانی + `cp /tmp/ipkillswitch.hosts.tmp /etc/hosts` | فقط یک helper متعلق به root که همه‌ی ورودی‌ها را اعتبارسنجی می‌کند |
| فایل‌های قوانین | در `/tmp` (قابل نوشتن برای هر کاربر) | در `/var/db/ipkillswitch` (فقط root، دسترسی 700)؛ ورودی‌ها از stdin |
| `/etc/hosts` | کپی کامل یک فایل از `/tmp` با دسترسی root | فقط فهرست دامنه؛ فقط `0.0.0.0` و `::` داخل بلوک مارکر |
| anchorهای Service Blocker و Threat Monitor | بار می‌شدند ولی ruleset اصلی به آن‌ها ارجاع نمی‌داد، پس **هرگز اجرا نمی‌شدند** | ارجاع داده می‌شوند و واقعاً اجرا می‌شوند |
| Strict VPN-Only روی VPNهای NetworkExtension (مثل NordVPN) | سرور VPN فقط از host routeها پیدا می‌شد که این VPNها ندارند؛ قفل خود VPN را هم می‌بست | سرور از `ServerAddress` در SystemConfiguration خوانده می‌شود |
| نشت DNS در Strict VPN-Only | DNS به روتر LAN آزاد بود | DNS (53 و 853) بیرون از تونل همیشه بسته است |
| anchorهای سیستمی `com.apple` | با قوانین کیل سوییچ حذف می‌شدند | حفظ می‌شوند |
| وضعیت pf بعد از بازگردانی | روشن می‌ماند | با توکن مرجع به حالت قبل برمی‌گردد |
| ری‌استارت یا کرش | قفل گم می‌شد؛ برنامه «غیرفعال» نشان می‌داد | Boot Guard قفل را قبل از ورود کاربر برمی‌گرداند؛ برنامه وضعیت را از helper می‌خواند |
| دستکاری فایروال | دیده نمی‌شد | هر ۱۰ ثانیه و بعد از هر تغییر شبکه بررسی و ترمیم می‌شود |
| IP عمومی | ۳ سرویس پشت سر هم، اولین جواب قبول؛ دو سرویس گاهی IPv6 برمی‌گرداندند | ۳ سرویس فقط IPv4، موازی، اجماع ۲ از ۳، بررسی دوباره در تناقض |
| چرخش IP خروجی VPN | کیل سوییچ را اجرا می‌کرد | در قفل VPN-Only تأییدشده، baseline به‌روز می‌شود |
| SSID ناخوانا | رشته‌ی ساختگی `Connected (en0)` که بعداً با SSID واقعی فرق داشت | `—` (نامعلوم)؛ تغییر شبکه حساب نمی‌شود |
| بررسی‌های همزمان | path monitor، تایمر، wake و رفرش دستی هم‌زمان اجرا می‌شدند | یکی‌یکی؛ درخواست‌های رسیده در حین اجرا ادغام می‌شوند |
| بازگردانی یا غیرفعال‌سازی ناموفق | وانمود به موفقیت | وضعیت قفل حفظ می‌شود و خطا نشان داده می‌شود |
| تست | ۲۰ تست Swift | ۵۴ تست Swift، ۸۷ تست helper، تست نشت روی شبکه‌ی واقعی، و workflow تست در CI |

---

## ۲. helper دارای دسترسی root

فایل: `Resources/ipkillswitch-pf-helper.sh` (نسخه‌ی 3). از Settings با «فعال‌سازی آنی» در مسیر `/Library/PrivilegedHelperTools/com.ipkillswitch.pf-helper` نصب می‌شود (مالک root:wheel، دسترسی 755).

### چرا؟

قانون sudoers در 3.4.3 این بود:

```
<user> ALL=(root) NOPASSWD: /sbin/pfctl, /usr/bin/killall -HUP mDNSResponder, /bin/cp /tmp/ipkillswitch.hosts.tmp /etc/hosts
```

با این قانون، هر پروسه‌ای که با حساب کاربر اجرا می‌شد می‌توانست بدون رمز این کارها را بکند:
* فایروال را خاموش کند (`pfctl -d`) یا قوانین دلخواه، از جمله `rdr`، بار کند و ترافیک را جای دیگری بفرستد.
* `/tmp/ipkillswitch.hosts.tmp` را بنویسد (هر کاربری در `/tmp` می‌نویسد) و با `sudo cp` آن را روی `/etc/hosts` بگذارد. با این کار مثلاً `bank.com` به سرور مهاجم اشاره می‌کرد.
* فایل‌های قوانین در `/tmp` را بین لحظه‌ی نوشتن و بار شدن عوض کند.

### قانون جدید

```
<user> ALL=(root) NOPASSWD: /Library/PrivilegedHelperTools/com.ipkillswitch.pf-helper
```

| فعل | کار | ورودی |
|---|---|---|
| `lock` | قفل کیل سوییچ (`block`) یا Strict VPN-Only (`vpn`) | آرگومان‌های اعتبارسنجی‌شده |
| `unlock` | برداشتن قفل | — |
| `status` | وضعیت به‌صورت `key=value` | — |
| `anchor-set blocker\|threats` | قوانین Service Blocker و Threat Monitor | stdin |
| `anchor-clear blocker\|threats` | حذف آن قوانین | — |
| `hosts-set` | بلوک sinkhole در `/etc/hosts` | فهرست دامنه از stdin |
| `flush-dns` | پاک کردن کش DNS | — |
| `boot` | بازگرداندن anchorها و قفل ذخیره‌شده هنگام بوت | — |
| `install` / `uninstall` | نصب و حذف | نام کاربر |
| `render`، `anchor-validate`، `hosts-render` | بدون root، برای تست | — |

### اعتبارسنجی

| ورودی | قاعده |
|---|---|
| `--tunnel` | `^(utun\|ipsec\|ppp\|tun\|tap\|wg)[0-9]{1,3}$`، حداکثر ۸ |
| `--endpoint` | IPv4 دقیق (بدون صفر ابتدایی) یا IPv6 معتبر؛ `0.0.0.0` و `::` رد می‌شوند؛ حداکثر ۳۲ |
| قوانین anchor | هر خط فقط `table <ipks_…>`، `block` یا `pass`. کلمه‌های `rdr`، `nat`، `binat`، `route-to`، `reply-to`، `dup-to`، `divert`، `anchor`، `load`، `file`، `set` و `scrub` رد می‌شوند. سپس با `pfctl -a … -n` تجزیه می‌شوند. حداکثر ۱ مگابایت |
| دامنه | `^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.…)+$`، حداکثر ۲۵۳ کاراکتر و ۲۰۰۰۰ دامنه. خطی که فاصله‌ی داخلی دارد (مثل `1.2.3.4 bank.com`) رد می‌شود و هرگز به یک نام تبدیل نمی‌شود |

همین قواعد در Swift هم هست (`FirewallLockPlan.validate`)، تا ورودی نامعتبر حتی قبل از درخواست دسترسی رد شود. اگر helper نصب نباشد، همان اسکریپت از داخل app bundle با پنجره‌ی رمز ادمین اجرا می‌شود. ورودی stdin در این حالت از یک پوشه‌ی موقت 700 در پوشه‌ی temp خود کاربر (نه `/tmp`) خوانده می‌شود و helper آن را مثل stdin اعتبارسنجی می‌کند.

---

## ۳. rulesetها

### قفل کیل سوییچ و Strict VPN-Only

نمونه: `lock --mode vpn --tunnel utun5 --endpoint 187.15.154.64 --allow-lan`

```
set skip on lo0
set block-policy drop
scrub-anchor "com.apple/*"            # anchorهای سیستم حفظ می‌شوند
nat-anchor "com.apple/*"
rdr-anchor "com.apple/*"
dummynet-anchor "com.apple/*"
pass out quick inet from any to { 187.15.154.64 } flags any keep state   # ۱. سرور VPN
pass in quick inet from { 187.15.154.64 } to any flags any keep state
anchor "com.ipkillswitch.locked/*"                                       # ۲. فقط قوانین block از Blocker و Threats
pass quick on utun5 all flags any keep state (if-bound)                  # ۳. داخل تونل
block drop out quick proto { tcp, udp } from any to any port { 53, 853 } # ۴. محافظ نشت DNS
pass out quick inet proto udp from any port 68 to any port 67 keep state # ۵. DHCP / DHCPv6 / NDP
...
pass out quick inet from any to { 10/8, 172.16/12, 192.168/16, 169.254/16, 224/4, 255.255.255.255 } ...  # ۶. LAN
pass out quick inet6 from any to { fe80::/10, fc00::/7, ff00::/8 } ...
block drop quick all label "ipkillswitch"                                # ۷. بقیه، IPv4 و IPv6
anchor "com.apple/*"
load anchor "com.apple" from "/etc/pf.anchors/com.apple"
```

با تنظیم «مسدودسازی کامل IPv6»، قبل از قانون تونل `block drop quick inet6 all` قرار می‌گیرد. این همان رفتار 3.4.3 است: IPv6 حتی داخل تونل هم بسته است، ولی سرور VPN با IPv6 همچنان در دسترس است.

دلیل این ترتیب:
* **همه‌ی قوانین `quick` هستند.** اولین تطابق تصمیم نهایی است.
* **سرور VPN قبل از anchorها.** «Anti-Tunnel Ports» در Service Blocker پورت‌های 500، 4500، 1194 و 51820 را می‌بندد. اگر قانون سرور VPN بعد از آن بود، خود VPN کاربر هم قطع می‌شد.
* **anchorها قبل از تونل.** قوانین block (مثلاً مسدود کردن رنج IP سرویس‌های AI) داخل تونل هم اعمال می‌شوند. زیر قفل فقط نسخه‌ی block-only این anchorها بار می‌شود، پس قانون `pass` یک ویژگی دیگر (مثل `pass out quick to 192.168.0.0/16` در Strict Guard) نمی‌تواند از قفل عبور کند یا اجازه‌ی DNS به روتر بدهد.
* **محافظ DNS قبل از LAN.** درخواست DNS به `192.168.x.1` به DNS اپراتور فرستاده می‌شود و نشت است.
* **`if-bound`.** state ساخته‌شده روی تونل به همان اینترفیس قفل است و بعد از قطع VPN نمی‌تواند از en0 خارج شود.
* **CGNAT (100.64/10) جزو LAN نیست.**

### بدون قفل، با anchorهای فعال

```
<محتوای /etc/pf.conf بدون تغییر>
anchor "com.ipkillswitch.full/*"
```

در 3.4.3 anchorها با `pfctl -a com.ipkillswitch.blocker -f …` بار می‌شدند، ولی `/etc/pf.conf` فقط به `com.apple/*` ارجاع می‌دهد. pf فقط anchorهایی را اجرا می‌کند که ruleset اصلی به آن‌ها ارجاع داده باشد، پس این قوانین هرگز اجرا نمی‌شدند. تست یکپارچه این را مستقیم بررسی می‌کند.

**تغییر رفتاری که باید بدانید:** چون anchorها حالا واقعاً اجرا می‌شوند، گزینه‌هایی مثل «Anti-Tunnel Ports» یا «Block SSH» واقعاً اثر دارند. اگر آن‌ها را روشن کرده باشید و VPN شما روی همان پورت‌ها باشد (مثلاً WireGuard روی 51820)، بیرون از Strict VPN-Only ممکن است VPN قطع شود. یا IP سرور را در Service Blocker وارد کنید، یا آن گزینه را خاموش کنید.

### مراحل `lock`

1. ruleset در `/var/db/ipkillswitch/` نوشته می‌شود.
2. با `pfctl -nf` بررسی می‌شود. اگر خطا داشته باشد، هیچ چیز بار نمی‌شود.
3. بار می‌شود.
4. pf با توکن مرجع (`pfctl -E`) روشن می‌شود. توکن قبلی بعد از گرفتن توکن جدید آزاد می‌شود، پس pf هیچ لحظه‌ای خاموش نمی‌شود.
5. `pfctl -F states`: اتصال‌های باز قبلی قطع می‌شوند.
6. بررسی می‌شود که قانون با برچسب `ipkillswitch` واقعاً فعال است.
7. با `--persist`، آرگومان‌ها برای Boot Guard ذخیره می‌شوند.

`unlock`: اگر anchor فعالی باشد، ruleset پایه (pf.conf به‌علاوه‌ی ارجاع) بار می‌شود و pf روشن می‌ماند. در غیر این صورت `/etc/pf.conf` بار و توکن آزاد می‌شود. اگر pf قبلاً خاموش بوده، دوباره خاموش می‌شود.

### Boot Guard

LaunchDaemon `com.ipkillswitch.bootguard` موقع بوت `helper boot` را اجرا می‌کند: anchorها و قفل ذخیره‌شده، **قبل از ورود کاربر و قبل از اجرای برنامه**، برمی‌گردند. تنظیم مربوط: «حفظ قفل فایروال بعد از ری‌استارت» (`persistLockAcrossReboot`، پیش‌فرض روشن).

---

## ۴. تغییرات Swift

| فایل | تغییر |
|---|---|
| `FirewallController.swift` (جدید) | کلاینت helper: `sudo -n` و در صورت عدم امکان، پنجره‌ی ادمین. پشتیبانی stdin. `ProcessRunner` خروجی و خطا را هم‌زمان می‌خواند (بدون deadlock) و SIGPIPE را نادیده می‌گیرد، تا helperی که زود خارج شود برنامه را نبندد |
| `FirewallPlan.swift` (جدید) | `FirewallLockPlan`، `HelperStatus`، `FeatureAnchor` |
| `PublicIPConsensus.swift` (جدید) | اجماع و `PublicIPVerdict` (تصمیم خالص و تست‌شده) |
| `IPAddressTools.swift` (جدید) | اعتبارسنجی IP و CIDR، پیشوند `/64` در IPv6، نام تونل |
| `KillSwitchEngine.swift` | همه‌ی عملیات pf از طریق helper. با helper آماده، pf **اول** اجرا می‌شود، بعد Wi-Fi و برنامه‌ها. بدون helper ترتیب 3.4.3 حفظ می‌شود، چون پنجره‌ی رمز بقیه را عقب می‌انداخت. `restoreNetwork` شکست فایروال را گزارش می‌کند |
| `NetworkInspector.swift` | اجماع موازی IPv4؛ `vpnServerAddresses()` از `ServerAddress`؛ SSID ناخوانا برابر `—`؛ خواندن امن خروجی پروسه‌ها |
| `AppCoordinator.swift` | بررسی‌های یکی‌یکی؛ تصمیم IP با اجماع و بررسی دوباره؛ چرخش خروجی VPN؛ تشخیص دستکاری؛ بازیابی وضعیت از helper بعد از اجرا؛ disarm و restore فقط با موفقیت واقعی |
| `ServiceBlocker.swift`، `ThreatMonitor.swift` | anchorها و hosts از طریق helper؛ حذف `/tmp`؛ حذف `set skip` از anchor (گزینه‌ها داخل anchor مجاز نیستند) |
| `Models.swift` | `persistLockAcrossReboot`، `strictVPNServerIPs`؛ پیش‌فرض `triggerOnVPNDrop` برای نصب جدید روشن شد. انتخاب قبلی کاربرانی که فایل تنظیمات دارند حفظ می‌شود |
| `SettingsView.swift` | توضیح Strict VPN-Only؛ فیلد IP سرور VPN؛ گزینه‌ی حفظ قفل بعد از ری‌استارت؛ وضعیت helper (نصب، قدیمی، نصب‌نشده) |

### تصمیم IP عمومی

| پاسخ سرویس‌ها | تصمیم |
|---|---|
| هیچ | تغییر نیست (آفلاین) |
| یکی، متفاوت | اجرا (fail-closed) |
| ۲ موافق، متفاوت | اجرا |
| متناقض | یک بار دوباره پرسیده می‌شود؛ اگر باز هم متفاوت بود، اجرا |
| متفاوت، **و** قفل Strict VPN-Only تأییدشده و خروجی روی تونل قفل | `vpnExitRotated`: baseline به‌روز و در آرشیو ثبت می‌شود، کیل سوییچ اجرا نمی‌شود |

دلیل ردیف آخر: زیر قفل، pf خود درخواست بررسی IP را فقط از تونل عبور می‌دهد، پس هر آدرسی که دیده شود آدرس خروجی VPN است. در تست زنده دیده شد که NordVPN روی همان `utun5` و ظرف چند دقیقه آدرس خروجی را از `187.15.154.116` به `187.15.154.71` تغییر داد. فقط در همین حالت وضعیت helper پرسیده می‌شود، پس بررسی‌های عادی هزینه‌ی اضافه ندارند.

---

## ۵. تست‌ها

| مجموعه | تعداد | اجرا |
|---|---|---|
| تست‌های Swift | ۵۴ (۲۰ تست 3.4.3 بدون تغییر رفتار، به‌علاوه‌ی ۳۴ تست جدید) | `swift test` |
| تست‌های helper | ۸۷ | `bash Tests/helper_tests.sh` |
| همه با هم | | `bash Tests/run_all.sh` (در CI با `.github/workflows/tests.yml`) |
| تست نشت روی شبکه‌ی واقعی | | `sudo bash Tests/integration_leak_test.sh` |

تست helper ثابت می‌کند:
* هر ruleset با گرامر واقعی pf (`pfctl -n`) تجزیه می‌شود.
* ترتیب قوانین درست است: سرور VPN، سپس anchor، سپس تونل، سپس DNS، سپس LAN.
* آخرین قانون block-all است و همه‌ی pass ها `quick` هستند.
* قفل هرگز به anchorهای full ارجاع نمی‌دهد.
* ورودی‌های تزریقی رد می‌شوند.
* قوانین `rdr`، `nat`، `route-to` و `table file` در anchor رد می‌شوند.
* `/etc/hosts` فقط sinkhole می‌گیرد و خطوط بیرون بلوک دست نمی‌خورند.
* فعل‌های root بدون root اجرا نمی‌شوند.

تست یکپارچه این‌ها را بررسی می‌کند: مسدود بودن IPv4، IPv6 و DNS؛ دسترسی LAN؛ قطع دانلود در حال اجرا؛ تشخیص دستکاری؛ عبور فقط از تونل در Strict VPN-Only؛ **اجرای واقعی anchor Blocker**؛ و برگشت وضعیت pf.

**وضعیت هنگام انتشار:**
* تست‌های Swift و helper همه پاس شدند.
* بیلد با `build_app.sh` موفق بود و helper داخل bundle است.
* روی مک توسعه با NordVPN وصل، `utun5` و `ServerAddress` درست خوانده شدند.
* **تست یکپارچه به رمز sudo نیاز دارد و باید روی دستگاه واقعی اجرا شود.**

---

## ۶. محدودیت‌ها

* **فقط Strict VPN-Only صفر نشت است.** در حالت عادی بین تغییر شبکه و اجرای کیل سوییچ یک بازه‌ی کوتاه تشخیص هست (تغییرات محلی زیر یک ثانیه؛ IP عمومی تا فاصله‌ی بررسی).
* **Strict VPN-Only به helper و آدرس سرور VPN نیاز دارد.** اگر آدرس سرور پیدا نشود، قفل اعمال نمی‌شود، چون خود VPN را هم می‌بست. محافظت عادی فعال می‌ماند و پیام راهنما نشان داده می‌شود. در این حالت IP سرور را در تنظیمات وارد کنید.
* **پنجره‌ی پایداری اتصال VPN (۵ ثانیه، از 3.4.3)** در حالت عادی تغییرات را نادیده می‌گیرد. زیر قفل Strict این اهمیتی ندارد.
* **پروسه‌ای با دسترسی root** می‌تواند pf را خاموش کند. برنامه این را ظرف حداکثر ۱۰ ثانیه می‌بیند و ترمیم می‌کند، ولی جلویش را نمی‌گیرد.
* **پروسه‌ای با حساب همین کاربر** می‌تواند helper را صدا بزند و مثلاً قفل را بردارد. این امکان بسیار کمتر از امکان قبلی (pfctl دلخواه و نوشتن hosts) است، ولی صفر نیست.
* **امضا ad-hoc است.**

---

## ۷. بازگردانی اضطراری

```bash
sudo ./restore_network.sh               # برداشتن قفل، جلوگیری از اعمال دوباره هنگام بوت، روشن کردن Wi-Fi
sudo ./restore_network.sh --uninstall   # و حذف helper، sudoers، Boot Guard و بلوک hosts
```
