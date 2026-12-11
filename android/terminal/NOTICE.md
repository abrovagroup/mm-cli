# Terminál (převzatý z Termuxu)

Zdrojové kódy v `src/` jsou knihovny `terminal-emulator` a `terminal-view` z
[termux/termux-app](https://github.com/termux/termux-app) ve verzi `v0.118.3`. Vycházejí z
[Terminal Emulator for Android](https://github.com/jackpal/Android-Terminal-Emulator) a podle
`LICENSE.md` Termuxu jsou pod licencí [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0).

Úpravy pro MM CLI:

- `TerminalSession` nespouští místní proces přes JNI (`JNI.java` a `src/main/jni` jsou pryč). Vstup
  posílá přes rozhraní `TerminalSession.Remote` na Mac a výstup z Macu dostává metodou `feed`.
- `TerminalView` je průhledný (`isOpaque` vrací `false`, bez relace se plocha vyčistí), aby terminál
  ležel na skle aplikace.
- Texty nabídky výběru jsou česky.
