# MM CLI

Terminál tohoto Macu v iPhonu. Po otevření aplikace je hned vidět shell Macu (zsh uživatele, domovská složka), `cd Desktop` je Plocha tohoto Macu. Shell má stejná práva jako uživatel přihlášený na Macu.

## Jak to funguje

- **`mac/`**: MM CLI Server, malý program ve Swiftu bez závislostí. Na portu 7722 přijímá WebSocket přes TLS a každému připojení otevře skutečný pseudoterminál s přihlašovacím shellem. Běží jako `/Applications/MM CLI Server.app`, spouští se po přihlášení (LaunchAgent `com.abrovagroup.mmcli.server`) a po pádu se sám znovu spustí.
- **`ios/`**: aplikace MM CLI pro iPhone (UIKit + [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 1.99.6 jako emulátor terminálu).

Relace na Macu přežije zavření aplikace i výpadek sítě. Výstup se mezitím ukládá (posledních 512 kB) a po návratu aplikace dostane jen to, co ještě neviděla. Zavřený shell (`exit`) aplikace hned nahradí novým. Nová relace z nabídky shell ukončí i s tím, co v něm běží.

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

Na Macu není Xcode, aplikace se sestavuje bez podpisu v GitHub Actions v soukromém repozitáři `abrovagroup/mm-cli` (workflow `iPhone`, spouští se při změně v `ios/`). Podepisuje se a kabelem nahrává tady:

```sh
git push                          # změny v ios/ → sestavení na GitHubu (~5 min)
gh run watch                      # počkat na sestavení
ios/scripts/sign-install.sh       # stáhne poslední úspěšné, vloží klíč a adresy Macu, podepíše, nahraje
```

Skript použije profil „iOS Team Provisioning Profile: \*“ a k němu certifikát z klíčenky (stejně jako aplikace Mail). **Certifikát platí do 30. 12. 2026, profil do 10. 1. 2027.** Potom aplikace v telefonu přestane jít spustit a je potřeba nový certifikát (Xcode, nebo klíč App Store Connect) a znovu `sign-install.sh`.

Když se změní adresa Macu v místní síti, stačí ji opravit v aplikaci, nebo aplikaci znovu nahrát (adresy se zjišťují při podpisu).

## Ovládání aplikace

- Klávesnice se otevře hned. Nad ní je lišta SwiftTermu: Esc, Ctrl, Tab, šipky, `~`, `|`, `/`, `-`.
- Velikost písma: roztažením dvěma prsty, nebo ⋯ → Větší / Menší písmo.
- Nahoře je stav spojení (zelená: připojeno, místní síť / Tailscale). Klepnutím na hlášku o výpadku se připojí znovu.
- Dlouhé podržení: výběr textu a kopírování. Odkazy http(s) se otevírají v Safari.

## Zkouška bez telefonu

```sh
ios/Tests/run.sh
```

Spustí server se zkušebním certifikátem na portu 7799 a proti němu síťovou část aplikace (`ios/Sources/Connection.swift`, nepotřebuje UIKit): připojení přes závod adres, příkazy v shellu, `cd Desktop`, velikost terminálu, odpojení a návrat bez ztráty i opakování výstupu, studený start s historií, převzetí relace, `exit`, nová relace, cizí certifikát, špatný klíč, 1,3 MB výstupu v pořadí, obnova zkrácené historie.

## Protokol

Binární zprávy jsou surová data terminálu oběma směry, textové zprávy JSON:

| směr | zpráva |
| --- | --- |
| aplikace → Mac | `{"type":"attach","token":…,"session":id,"offset":n,"cols":c,"rows":r}`, `{"type":"resize","cols":c,"rows":r}`, `{"type":"kill"}` |
| Mac → aplikace | `{"type":"attached","mode":"new" \| "resume" \| "replay","offset":n}`, `{"type":"exit","code":n}`, `{"type":"detached"}`, `{"type":"denied"}` |

`offset` je počet bajtů výstupu relace, které už terminál v aplikaci zobrazil. `resume` pošle jen zbytek, `replay` celou uloženou historii do vyčištěného terminálu.
