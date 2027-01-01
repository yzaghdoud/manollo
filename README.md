# Manollo

Mac-app die overleggen opneemt, er een transcript met sprekers en een korte samenvatting van maakt, en waarmee je in andere apps kunt dicteren. Alles gebeurt op je eigen Mac. De gesprekken staan versleuteld in een eigen kluis.

Dit is een testversie. Hij is niet door Apple gekeurd.

## Installeren

Nodig: een Mac met Apple-chip, macOS 26 of hoger en ongeveer 5 GB vrije ruimte tijdens het installeren.

1. Ga naar [Releases](../../releases/latest) en download **beide** bestanden: `Manollo.dmg` en `Manollo.002.dmgpart`. De app is te groot voor een enkel bestand.
2. Laat ze in dezelfde map staan en verander de namen niet. Open dan `Manollo.dmg`. Het andere bestand open je niet zelf.
3. Sleep **Manollo testversie** naar Programma's en open de app.
4. macOS houdt hem de eerste keer tegen. Kies Gereed en ga naar Systeeminstellingen, Privacy en beveiliging. Klik daar bij Manollo testversie op Open toch.

Meer uitleg over opnemen, dicteren, importeren en Claude staat in [Lees mij.txt](Lees%20mij.txt).

Vertel anderen vooraf dat je een gesprek opneemt. De app laat tijdens een opname niets zien.

## Feedback

Werkt er iets niet, of heb je een idee? [Vul het korte formulier in](../../issues/new/choose). Je hebt er een gratis GitHub-account voor nodig. Meldingen zijn openbaar, dus zet er geen gesprekken of namen van anderen in.

## Zelf bouwen

Nodig: Xcode 27 of hoger in `/Applications/Xcode.app`, [xcodegen](https://github.com/yonaskolb/XcodeGen) en ongeveer 20 GB vrije ruimte.

Spraakmotor en modellen ophalen (ongeveer 2,5 GB):

```bash
./haal-modellen.sh
```

App en dmg maken, zonder ontwikkelaarsaccount:

```bash
./deel.sh
```

De dmg staat daarna in `uitgave/`. De tests van de kluis en de verwerking:

```bash
cd GesprekkenKit && swift test
```

Werk je met Claude Code, open dan deze map. In `CLAUDE.md` staat hoe het project in elkaar zit.

## Windows

Er is geen Windows-versie. De app is in Swift geschreven en gebruikt onderdelen van macOS voor het scherm, het opnemen, het dicteren en de samenvattingen. Die moeten voor Windows opnieuw gebouwd worden. De spraakmodellen zijn wel bruikbaar, en `GesprekkenKit` laat zien hoe de kluis en de verwerking werken.

## Onderdelen van anderen

De gebruikte modellen en bibliotheken staan met hun licenties in [Spraak/Licenties](Spraak/Licenties).
