# IP Kill Switch

برنامه‌ی نوار منوی macOS که جلوی نشت IP واقعی شما را می‌گیرد: اگر VPN قطع شود، شبکه عوض شود یا IP عمومی تغییر کند، اینترنت فوراً بسته می‌شود.

## حالت‌ها

* **قفل VPN (پیش‌فرض، بدون نشت):** از لحظه‌ی فعال‌سازی، فایروال pf فقط تونل VPN و سرور VPN را باز می‌گذارد. اگر VPN قطع شود هیچ بسته‌ای بیرون نمی‌رود، حتی پیش از آن‌که برنامه متوجه قطعی شود. DNS بیرون از تونل و IPv6 هم بسته‌اند.
* **واکنشی:** برای استفاده بدون VPN. تغییر IP، شبکه یا Wi-Fi دیده می‌شود و کیل سوییچ اجرا می‌شود. این حالت یک بازه‌ی کوتاه تشخیص دارد.

## نصب

```bash
./build_app.sh          # تست‌ها را اجرا می‌کند و IPKillSwitch.app را می‌سازد (arm64 و x86_64)
```

سپس در برنامه به **Settings → Protection Mode & Firewall Helper → Install Helper** بروید. یک بار رمز ادمین خواسته می‌شود.

## بازگردانی اضطراری

```bash
sudo ./restore_network.sh
```

## تست

```bash
bash Tests/run_all.sh                          # تست‌های واحد، helper و syntax (بدون root)
sudo bash Tests/integration_leak_test.sh       # تست نشت روی شبکه‌ی واقعی (حدود ۱ دقیقه قطعی اینترنت)
.build/debug/IPKillSwitch --diagnose           # آنچه برنامه از شبکه می‌بیند، به‌صورت JSON
```

## مستندات

* [docs/TECHNICAL.md](docs/TECHNICAL.md): معماری، مدل امنیتی helper، قوانین pf، همه‌ی اصلاحات و محدودیت‌ها
* [CHANGELOG.md](CHANGELOG.md)
