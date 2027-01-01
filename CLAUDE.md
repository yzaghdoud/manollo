# Manollo

Mac-app in SwiftUI voor opnemen, uitschrijven en dicteren, volledig lokaal. Code, commentaar en schermteksten zijn Nederlands. De app heette eerst Gesprekken; die naam staat nog in het project, de modules en de bundel-id's.

## Indeling
- `App/`: schermen, opnemen (`Opnemen/`), dicteren (`Dicteren/`), importeren (`Importeren/`). `Proef.swift` is alleen voor testbouwen.
- `GesprekkenKit/`: kluis, database, zoeken, importeren en wat Claude mag. Hier staan de tests.
- `Spraak/`: spraak naar tekst en sprekers herkennen.
- `Koppeling/`: het hulpprogramma (MCP) waarmee Claude vragen aan de app stelt.
- `Ophaler/`: het enige onderdeel dat internet op mag.
- `project.yml`: bron van het Xcode-project. Wijzig dit bestand en draai `xcodegen`; het Xcode-project zelf niet met de hand aanpassen.

## Regels
- De hoofdapp krijgt geen netwerkrecht. Wat internet nodig heeft, hoort in `Ophaler/`.
- Gesprekken, wachtwoorden en sleutels komen nooit in logs.
- Claude kan via de koppeling niets verwijderen en geen audio exporteren.
- `team TEAMID0000` en `nl.voorbeeld` in `project.yml` en de entitlements zijn invulwaarden, alleen nodig voor een bouw met een eigen ontwikkelaarsaccount. `./deel.sh` werkt zonder.

## Bouwen en testen
- Eerst `./haal-modellen.sh`.
- Testbouw: `./bouw.sh DelenProef`. Uitgave: `./deel.sh`.
- Tests: `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer && cd GesprekkenKit && swift test`.
