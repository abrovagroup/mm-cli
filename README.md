# MM CLI

Terminál tohoto Macu v iPhonu. Po otevření aplikace je hned vidět shell Macu (zsh uživatele, domovská složka), `cd Desktop` je Plocha tohoto Macu. Shell má stejná práva jako uživatel přihlášený na Macu.

## Jak to funguje

- **`mac/`**: MM CLI Server, malý program ve Swiftu bez závislostí. Na portu 7722 přijímá WebSocket přes TLS a každému připojení otevře skutečný pseudoterminál s přihlašovacím shellem. Běží jako `/Applications/MM CLI Server.app`, spouští se po přihlášení (LaunchAgent `com.abrovagroup.mmcli.server`) a po pádu se sám znovu spustí.
- **`ios/`**: aplikace MM CLI pro iPhone (UIKit + [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 1.99.6 jako emulátor terminálu).
- **`android/`**: aplikace MM CLI pro Android (Kotlin, Jetpack Compose, OkHttp; terminál převzatý z Termuxu, viz `android/terminal/NOTICE.md`).

Nová relace se zakládá v přehledu relací (klepnutí na spodní lištu). Relace přežije zavření aplikace i výpadek sítě. Výstup se mezitím ukládá (posledních 512 kB) a po návratu aplikace dostane jen to, co ještě neviděla. Po `exit` se relace zavře (poslední relace dostane nový shell). Zavření relace ukončí její shell i na Macu.

**Otevřené relace iTerm2** se v telefonu objeví automaticky jako další relace. Každý rozdělený panel má vlastní relaci. Nové a zavřené panely aplikace průběžně přidává a odebírá. Po výběru se obnovuje viditelný text obrazovky a klávesnice píše přímo do stejného panelu na Macu. Barvy a historie nad obrazovkou zůstávají dostupné v iTerm2. V relacích s Claudem nebo Codexem se otevře režim **Čtení**. Dotazy a odpovědi se zalomí podle telefonu, výpis nástroje rozbalíš klepnutím a dole můžeš napsat zprávu. Přepínač **Terminál** na spodní liště vrátí původní zobrazení a klávesnici pro výběr voleb nebo potvrzení příkazu. Režim se pamatuje pro každou relaci. Tyto relace se zavírají v iTerm2 na Macu. Při prvním použití potvrď na Macu oprávnění pro MM CLI Server ovládat iTerm2. Volba je také v Nastavení systému → Soukromí a zabezpečení → Automatizace.

Server spouští zsh přes vlastní `ZDOTDIR` (`~/Library/Application Support/MM CLI/zsh/.zshenv`). Ten hned vrátí původní `ZDOTDIR`, načte běžné nastavení a přidá dva háčky, které aplikaci neviditelnými sekvencemi OSC 7722 hlásí složku a běžící příkaz (název relace, oznámení o konci dlouhého příkazu, nová relace ve stejné složce). Stav Clauda (pracuje, čeká na odpověď, hotovo) hlásí sám Claude Code sekvencemi OSC 7501. Nic se kvůli tomu v nastavení Clauda nemění.

Aplikace zkouší všechny adresy Macu najednou a použije první, která odpoví: adresu v místní síti, jméno `*.local` a adresu i jméno v Tailscale. Doma a v kanceláři jde přímo po Wi-Fi, odjinud přes Tailscale (v telefonu musí být zapnutý). Adresy jdou změnit v aplikaci (⋯ → Adresy Macu).

## Zabezpečení

- Klíč (256 bitů) a certifikát vznikají při prvním `mac/install.sh` v `~/Library/Application Support/MM CLI` (jen pro vlastníka). Do aplikace se vkládají až při podpisu na tomto Macu, takže v repozitáři ani v sestavení z GitHubu nejsou.
- Aplikace přijme jen server s přesně tímto certifikátem (otisk SHA-256), server pustí k shellu jen připojení, které v první zprávě pošle klíč. Jinak spojení do 10 s zavře.
- Nový klíč: smazat `~/Library/Application Support/MM CLI`, spustit `mac/install.sh` a aplikaci nahrát znovu (`ios/scripts/sign-install.sh`). Stará aplikace se pak nepřipojí.
- `.dev/MMCLI.ipa` obsahuje klíč, nikam ho neposílat.

## Instalace na Mac

```sh
mac/install.sh            # klíče (jen poprvé), sestavení, /Applications/MM CLI Server.app, spuštění
mac/install.sh --remove   # vypnout a odebrat (klíče zůstanou)
```

Plocha, Dokumenty a Stažené fungují hned. Pro úplný přístup (Mail, Zprávy, Time Machine…) přidat **MM CLI Server** v Nastavení systému → Soukromí a zabezpečení → Plný přístup k disku a server restartovat:

```sh
launchctl kickstart -k gui/$(id -u)/com.abrovagroup.mmcli.server
```

Podpis certifikátem Developer ID je stálý, oprávnění tedy vydrží i aktualizace serveru. Záznam: `~/Library/Logs/MM CLI/server.log`.

Mac nesmí usínat (`pmset -g`: `sleep 0`), jinak se k němu telefon nepřipojí.

## Aplikace do iPhonu (bez Xcode)

Na Macu není Xcode, aplikace se sestavuje bez podpisu v GitHub Actions ve veřejném repozitáři `abrovagroup/mm-cli` (workflow `iPhone`, spouští se při změně v `ios/`; veřejný repozitář má minuty zdarma, tajemství v něm nejsou). Snímky obrazovky ze simulátoru: workflow `iPhone náhled` (`gh workflow run "iPhone náhled"`, výsledek jako artefakt). Podpis a instalaci zajišťuje tento Mac.

```sh
git push                          # změny v ios/ → sestavení na GitHubu (~5 min)
gh run watch                      # počkat na sestavení
ios/scripts/sign-install.sh       # stáhne poslední úspěšné, vloží klíč a adresy Macu, podepíše, nahraje
```

### Aktualizace přes Wi-Fi

Při prvním nastavení připoj odemčený iPhone kabelem, potvrď důvěru a ve Finderu vyber iPhone → Obecné → „Zobrazovat tento iPhone při připojení k Wi-Fi“ → Použít. Pak odpoj kabel. Mac a iPhone musí být na stejné místní síti. [Návod Apple](https://support.apple.com/cs-cz/102471)

```sh
idevice_id -n                     # ověří viditelnost spárovaného telefonu na síti
ios/scripts/sign-install.sh --wifi
```

Bez přepínače skript u dostupného telefonu upřednostní Wi-Fi. Přepínač `--usb` vybere kabel. Při více telefonech nastav `MM_UDID` na identifikátor vybraného zařízení. Za přepínač lze přidat cestu k místnímu `MMCLI-unsigned.zip`. Když je telefon offline, `--sign-only` připraví podepsaný balíček `.dev/MMCLI.ipa` pro pozdější instalaci.

Skript použije profil „iOS Team Provisioning Profile: \*“ a k němu certifikát z klíčenky (stejně jako aplikace Mail). **Certifikát platí do 30. 12. 2026, profil do 10. 1. 2027.** Potom aplikace v telefonu přestane jít spustit a je potřeba nový certifikát (Xcode, nebo klíč App Store Connect) a znovu `sign-install.sh`.

Když se změní adresa Macu v místní síti, stačí ji opravit v aplikaci, nebo aplikaci znovu nahrát (adresy se zjišťují při podpisu).

## Ovládání aplikace

Vzhled vychází z aplikace Mail („sklo a atmosféra“): za terminálem jsou měkká barevná světla, terminál leží na skle, ovládání je ve skleněných kapslích. Každá relace má vlastní barvu (Rubín, Oceán, Smaragd, Jantar, Fialka, Růže, Břidlice, Grafit) jako projekty v Mailu; při přepnutí relace se do ní prolne celé pozadí.

- **Rozbitý roh**: levý horní roh displeje (na výšku) zůstává prázdný. V rohu ani vpravo nahoře není žádné tlačítko (relace jsou dole, akce na liště nad klávesnicí), jen při výpadku spojení se vedle rohu objeví stav se „Zkusit znovu“. Terminál jde normálně přes celou plochu i pod roh; co tam není vidět, stačí odrolovat. Okna zespodu do rohu nesahají, s klávesnicí se jejich obsah odsadí pod něj. Na šířku se roh přepočítá podle otočení telefonu. Velikost se vyznačí tažením v Nastavení → Rozbitý displej → Vyznačit rozbité místo, tamtéž jde vypnout.
- **Spodní lišta** (klávesnice schovaná): vlevo klávesnice, u Clauda, Codexu a iTerm2 přepínač Čtení / Terminál (klepnutí na už vybraný Terminál otevře klávesnici, tah po přepínači přepne). Uprostřed vybraná relace s dlaždicí, stavem a tečkami pořadí. Vpravo Napsat, podržením akce.
- **Relace**: tah do strany po spodní liště nebo od okraje displeje přepne na další / předchozí relaci (obrazovka jede s prstem, po puštění se dokončí nebo vrátí). Klepnutí nebo tah nahoru po liště otevře **přehled relací**: tah doleva zavře, tah doprava přejmenuje, podržení nabídne barvu, novou relaci ve stejné složce, restart a zavření, Upravit mění pořadí. Dole rychlé spuštění (Terminál, Claude, Pokračovat), nedávné složky, Příkazy, Gesta a Nastavení. Podržení spodní lišty otevře nabídku relace. Tečka v rohu dlaždice: zelená pulzující pracuje, oranžová čeká na odpověď nebo se něco stalo, žlutá připojuje se, červená bez spojení.
- **Rychlé odpovědi**: když Claude čeká na volbu, nad lištou se objeví 1, 2, 3 a Esc (ve čtení i Volby pro šipky); když pracuje, Přerušit.
- **Akce** (podržení Napsat, ✳ na liště nad klávesnicí): Napsat, fotka na Mac, Příkazy, Claude (spustit / pokračovat / vybrat konverzaci, přerušit, přepnout režim ⇧⇥, upravit předchozí zprávu, příkazy `/clear`, `/compact`, `/context`, `/model`…), písmo, znovu připojit, Nastavení.
- **Lišta nad klávesnicí**: vlevo schovat klávesnici, uprostřed posuvné klávesy (Napsat, esc, ⇧⇥, šipky s opakováním, tab, ctrl, option, ^C, ⇧↵ nový řádek bez odeslání, symboly, home, end), vpravo akce. Tah dolů po liště klávesnici schová.
- **Napsat**: okno s běžnou klávesnicí (opravy, diktování), historií a fotkami. Fotka se nahraje na Mac do `~/Library/Caches/MMCLI/uploads` (maže se po 7 dnech) a do zprávy se vloží cesta, takže ji Claude uvidí. Odeslání vloží text do terminálu (s novými řádky) a pošle Enter; neodeslaný text zůstane jako koncept.
- **Příkazy**: Claude a vlastní příkazy (přidat, upravit, přesunout, smazat).
- **Další gesta**: dvěma prsty do strany: další relace; dolů: schovat klávesnici; nahoru: klávesnice (u konverzace Napsat); roztažení: písmo. Podržení textu: výběr a kopírování. Odkazy http(s) se otevírají v Safari. Přehled všech gest je v přehledu relací (Gesta); prvních pár spuštění ukáže tip dole.
- **Oznámení**: když Claude dokončí práci nebo čeká na odpověď, nebo doběhne příkaz delší než 20 s (nastavitelné). V jiné relaci se ukáže bublina dole (klepnutí přepne, tah dolů zavře), s aplikací na pozadí oznámení iOS. Po zamčení telefonu iOS aplikaci za chvíli uspí; spolehlivá oznámení i potom by potřebovala Apple Push (APNs).
- **Nastavení**: vzhled tmavý / světlý / podle systému, barva relace, rozbitý roh, písmo, kurzor, hmatová odezva, oznámení, adresy Macu.

## Aplikace pro Android

Stejný server, protokol a vzhled jako iPhone (atmosféra a sklo podle Mailu, prázdný levý horní roh, relace na spodní liště, tah do strany přepíná relace, přehled relací, režim Čtení pro Clauda a Codex, rychlé odpovědi 1 / 2 / 3 / Esc, lišta kláves nad klávesnicí, okno Napsat s běžnou klávesnicí). Otevřené panely iTerm2 z Macu se objeví jako další relace (zrcadlení obrazovky, psaní do panelu, čtení u Clauda a Codexu). Zatím bez posílání fotek, oznámení na pozadí a vlastních příkazů. Relace založené v iPhonu vidí jen iPhone a naopak (server je jinému telefonu nevypisuje).

Sestavuje se v GitHub Actions (workflow `Android`, ubuntu, při změně v `android/`), výsledek je artefakt `mmcli-android` s `MMCLI.apk`. Jde to i na tomto Macu (Java 17 z Homebrew, Android SDK v `~/Library/Android/sdk`, Gradle 8.11.1): `gradle -p android assembleRelease`.

```sh
android/scripts/install-usb.sh                    # stáhne poslední APK z GitHubu, přepodepíše, nainstaluje a propojí s Macem
android/scripts/install-usb.sh cesta/k/app.apk    # místní sestavení
android/scripts/install-usb.sh --setup-only       # jen znovu propojit (nové adresy Macu)
```

V telefonu musí být zapnuté **Ladění přes USB** a u Xiaomi i **Instalace přes USB**. Propojení s Macem (klíč, otisk certifikátu, adresy) jde do aplikace kabelem při instalaci, v APK ani na GitHubu není. Aplikace ho uloží jen pro sebe a nezálohuje ho.

Trvalý podpisový klíč je v `~/Library/Application Support/MM CLI/android-release.p12` (heslo vedle v `android-release.pass`), vznikne při první instalaci. **Zálohuj ho**: bez něj nová verze nepůjde nainstalovat přes starou.

## Zkouška bez telefonu

```sh
ios/Tests/run.sh
```

Spustí server se zkušebním certifikátem na portu 7799 a proti němu síťovou část aplikace (`ios/Sources/Connection.swift`, nepotřebuje UIKit): připojení přes závod adres, příkazy v shellu, `cd Desktop`, velikost terminálu, odpojení a návrat bez ztráty i opakování výstupu, studený start s historií, převzetí relace, `exit`, nová relace, cizí certifikát, špatný klíč, 1,3 MB výstupu v pořadí, obnova zkrácené historie, integrace shellu (OSC 7722), nahrání fotky, ukončení zavřené relace.

S otevřeným iTerm2 lze spustit `MM_TEST_ITERM=1 ios/Tests/run.sh` pro kontrolu seznamu panelů a obnovení jejich obrazovky po odpojení.

## Protokol

Binární zprávy jsou surová data terminálu oběma směry, textové zprávy JSON:

| směr | zpráva |
| --- | --- |
| aplikace → Mac | `{"type":"attach","token":…,"session":id,"offset":n,"cols":c,"rows":r}`, `{"type":"resize","cols":c,"rows":r}`, `{"type":"kill"}`, `{"type":"killSession","session":id}`, `{"type":"upload","id":x,"name":n,"data":base64}` |
| Mac → aplikace | `{"type":"attached","mode":"new" \| "resume" \| "replay","offset":n}`, `{"type":"exit","code":n}`, `{"type":"detached"}`, `{"type":"denied"}`, `{"type":"uploaded","id":x,"path":p}`, `{"type":"uploadFailed","id":x,"reason":r}` |

Klient může místo `attach` poslat `desktopAttach` se stejným klíčem a identifikátorem `iterm:<UUID>`. Zpráva `desktopSync` po přihlášení vrací `desktopSnapshot` se seznamem panelů a u zrcadlené relace také s textem obrazovky. Binární vstup z tohoto spojení míří do určeného panelu.

`offset` je počet bajtů výstupu relace, které už terminál v aplikaci zobrazil. `resume` pošle jen zbytek, `replay` celou uloženou historii do vyčištěného terminálu.

Ve výstupu shellu: `ESC ] 7722 ; cwd ; /cesta BEL` u každé výzvy, `ESC ] 7722 ; cmd ; příkaz BEL` před spuštěním příkazu, `ESC ] 7722 ; done ; kód BEL` po jeho konci.
