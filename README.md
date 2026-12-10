# TouchPlus 🦀

Утиліти для старого MacBook Pro з Touch Bar (перевірено на MacBookPro13,2, macOS Sequoia через OpenCore Legacy Patcher).

## TouchPlus — тач-бар
- Піксельний краб Claude: показує статус сесії Claude Code або корисні поради.
- Курси € і $ у злотих (НБП).
- CPU, температура процесора, RAM, оберти кулера (через SMC).
- Жести по всьому тач-бару: два пальці — гучність, три — яскравість.
- Тап по крабу відкриває меню:
  - 🧭 **Програми**: міні-Dock. Тап відкриває програму, утримання (стає червоним) закриває її.
  - ☕ **Не засинати**: Mac не засинає, доки не вимкнеш.
  - 🎲 **Так чи ні?**: випадкова відповідь.
- Shift+Cmd перемикає мову (потрібен дозвіл «Універсальний доступ»).

Збірка (потрібні лише Command Line Tools):

```bash
cd TouchPlus && ./build.sh && cp -R TouchPlus.app /Applications/
```

Використовує приватні API Touch Bar (DFRFoundation), тому працює лише поза App Store.

## KeyboardFix — розкладка «Ukrainian (і-и fix)»
Українська розкладка з переставленими і↔и для клавіатур, де гравіювання цих літер переплутане.

```bash
cd KeyboardFix && swiftc kbfix.swift -framework Carbon -o kbfix && ./kbfix make && ./kbfix enable
```
