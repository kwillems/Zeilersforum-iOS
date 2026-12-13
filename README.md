# Zeilersforum-app voor iPhone en iPad

App voor [zeilersforum.nl](https://zeilersforum.nl) op iPhone en iPad, te vinden in de [App Store](https://apps.apple.com/nl/app/zeilersforum/id6844092293). De Android-versie staat in een eigen repo, [Zeilersforum](https://github.com/kwillems/Zeilersforum). Daar is uitgezocht hoe het forum werkt. Deze app gebruikt dezelfde aanpak, vertaald naar Swift.

## Functies

### Lezen
- Tabbladen **Recent** (Recente discussies, periode instelbaar), **Forum** (categorieën en subcategorieën), **Zoeken** (hele bericht of alleen titels; afgelopen jaar of alles) en **Mijn** (meegedaan, zelf gestart, favorieten, abonnementen)
- Onderwerpen lezen met foto's, citaten, spoilers, tabellen, smileys (als emoji), video-links en bijlagen; pagina's laden vanzelf bij tijdens het scrollen, omlaag én omhoog
- Citaten krijgen de kop "X schreef:"
- Spoilers zijn ingeklapt, met de titel (of "Spoiler") en Tonen/Verbergen. Bij citeren blijft het `[spoiler]…[/spoiler]`; in zoekresultaten staat alleen `[spoiler]`
- Volgorde **oud → nieuw** of **nieuw → oud**, "verder waar je was gebleven", naar een bepaalde pagina, of met de pijlen linksonder in één keer naar het begin of het einde (ook bij heel lange onderwerpen). Zijn er nieuwe berichten, dan opent een onderwerp (bij oud → nieuw, met "verder waar je was" aan) bij wat het eerst komt: waar je was gebleven of het eerste nieuwe bericht
- Nieuwe berichten krijgen het label "Nieuw". Na het lezen verdwijnt "N nieuw" meteen uit de lijst
- Vastgezette onderwerpen herken je in alle stijlen aan een speldje: in Classic onder het aantal reacties in het gele vak, in Clean als labeltje naast het aantal reacties, in Lime rechtsboven op een zwart rondje (in het donker andersom)
- Na een sprong licht de kop van het bericht even op, met een labeltje dat zegt waarom: "Hier was je", "Eerste nieuwe", "Jouw bericht" of "Gelinkt bericht"
- "Wie leest er mee?" bovenaan een onderwerp (als je bent ingelogd)
- Fotoviewer met vegen en zoomen; foto's in berichten altijd laden, alleen via wifi, of pas na een tik
- Forumlinks in berichten openen in de app
- Favorieten en abonnementen: in het menu ⋯ van een onderwerp **Toevoegen aan favorieten** en **Abonneren op reacties** (dan stuurt het forum je een mail bij nieuwe reacties), en weer terug. De lijsten staan onder Mijn
- Als gelezen markeren: alles in één keer (in Recent naast de tellers, en met het vinkje rechtsboven in Forum) of per categorie (vinkje rechtsboven in de categorie). Altijd eerst een vraag, want het geldt ook op de website en kan niet ongedaan worden gemaakt
- Via ⋯ bij een bericht: **Kopieer tekst** en **Kopieer link naar dit bericht**; tekst selecteren met lang indrukken
- Een categorie wordt al opgehaald zodra je hem aanraakt, niet pas bij loslaten
- Threads verbergen (aan te zetten onder Instellingen → Lezen): bij elke thread in Recent, de categorieën en Mijn een knop (doorgestreept oog, of naar links vegen) om die weg te halen, met "Ongedaan maken". Onder Instellingen zie je welke threads verborgen zijn en kun je ze weer tonen
- Leden negeren via ⋯ bij een bericht: hun berichten en citaten worden ingeklapt met "Tonen", hun onderwerpen en privéberichten weggelaten. De lijst staat alleen op het toestel: Instellingen → Lezen → Genegeerde leden
- Berichten melden aan de moderators via ⋯ bij een bericht, met een reden en eventueel een toelichting, ingelogd via het meldformulier van het forum, als gast per e-mail aan de beheerders

### Schrijven
- Reageren, citeren, nieuw onderwerp, eigen berichten bewerken en verwijderen
- Opmaakbalk (vet, cursief, onderstrepen, doorhalen, citaat, link, lijsten, kleur, grootte, afbeelding, video, code, spoiler, centreren), de smileys van het forum, en een Voorbeeld dat het forum zelf opmaakt. De opmaakbalk staat onderaan (boven het toetsenbord) of bovenaan: Instellingen → Schrijven (ook bij privéberichten)
- Het schrijfvak staat bij het onderwerp, zodat je tijdens het schrijven kunt blijven lezen en scrollen: op de iPad ernaast, met een greep op de scheidslijn en de knop Breder/Smaller; op de iPhone als blad op half scherm, met het onderwerp erboven. "Citeer" bij een ander bericht voegt het citaat toe aan wat je al schrijft. Met de knop Volledig scherm vult het schrijfvak het hele scherm (op de iPhone: het blad helemaal omhoog), en met dezelfde knop ga je terug. De app onthoudt je laatste keuze (volledig scherm of niet, en de breedte) voor de volgende keer. Moet een moderator je bericht eerst goedkeuren (zoals in "Te koop aangeboden"), dan toont de app de melding van het forum; je bericht verschijnt pas na goedkeuring
- Bijlagen: foto's (verkleind tot max. 1024 px), met "Invoegen" op de plek van de cursor, en bestanden van de typen die het forum toestaat (max. 6 per bericht)
- Emoji: het forum kan de meeste emoji niet opslaan. Emoji waar het forum een smiley voor heeft (🙂 😉 😀 …) worden bij versturen die smiley, de rest wordt weggelaten, met vooraf een venster "Versturen zonder" of "Aanpassen". In een titel worden alle emoji weggelaten. Geldt ook voor privéberichten
- Privéberichten: postvak in, verzonden, lezen, beantwoorden, nieuw bericht, met teller voor ongelezen berichten. Losse adressen in een bericht zijn klikbaar (uddeIM doet dat zelf niet). Het scherm sluit pas als het forum het verzenden bevestigt; anders blijft je tekst staan met de vraag eerst bij Verzonden te kijken
- Opmaak in privéberichten: de opmaakbalk toont alleen wat uddeIM kent (vet, cursief, onderstrepen, link, lijsten, kleur, grootte, afbeelding via een link en de eigen smileys van uddeIM; geen doorhalen, citaat, code, spoiler of centreren). Afbeeldingen alleen via https. Plaatjes van andere sites dan zeilersforum.nl laden in een privébericht pas na een tik, zodat een afzender niet kan zien wanneer je het bericht opent
- Privéberichten verwijderen: naar links vegen, of meerdere tegelijk via **Selecteer** rechtsboven (zoals in Mail) met **Selecteer alles**; altijd met **Ongedaan maken**. Verwijderde berichten staan nog 48 uur in de **Prullenbak** (derde keuze naast Postvak in en Verzonden), vanwaar je ze met **Zet terug** terugzet. Lezen en definitief verwijderen kan daar niet, net als op de site

### Account
- Inloggen (wachtwoord in de sleutelhanger), automatisch opnieuw inloggen als de sessie verlopen is: het forum stuurt je na het inloggen meteen door naar de pagina die je wilde zien, en na een kwartier stilte gaat het eerste verzoek alleen, zodat het forum de onthoud-mij-cookie niet als gestolen ziet
- Onder Instellingen: de forumregels, de normen voor kindveiligheid, het privacybeleid, contact met de beheerders, en account verwijderen (per e-mail aan de beheerders)

### Veiligheid en privacy
- De app praat alleen met zeilersforum.nl, en alleen via https (ook na een doorverwijzing). Links in berichten openen alleen als https, http of mailto; forumlinks alleen naar een onderwerp
- Wachtwoord in de sleutelhanger (alleen dit toestel); cookies en bewaarde pagina's gaan niet mee in de iCloud-back-up
- Uitloggen wist inlog, cookies, bewaarde pagina's en foto's, en logt ook op het forum uit. Lukt het wissen niet aantoonbaar, dan logt de app niet meer vanzelf in tot je zelf inlogt
- Wat je doet, hoort bij het account waarmee je het begon: na uitloggen of een ander account wordt een oud formulier of een oude actie (favoriet, verwijderen) niet meer verstuurd, en een actie gaat nooit vanzelf een tweede keer. Een open schrijfvak verdwijnt bij een ander account
- Foto's worden niet uit het eigen netwerk van de lezer gehaald en zijn hooguit 25 MB; de fotocache hoort bij één sessie, en plaatjes van andere sites gaan zonder cookies
- Geen advertenties, geen trackers, geen analyse

### Uiterlijk en instellingen
- Drie stijlen, zoals de Android-app (Instellingen → Uiterlijk), elk licht, donker of volgens het systeem:
  - **Classic** (standaard): de huisstijl van de site, met blauwe kopbalk en zeillogo, grijze kopjes, titels in het forumblauw op witte rijen en vastgezette onderwerpen lichtgeel. Links in elke rij staat het aantal reacties zoals de site het toont (bijv. "10.1K"), rechts het aantal keer bekeken
  - **Clean**: rustig, met losse kaarten en een zacht blauwpaars accent
  - **Lime**: tegels op gebroken wit of diep zwart (op de iPad rechtop 2 naast elkaar, liggend 3), een tegel met nieuwe berichten zachtgeel met groot "+N", limoengeel accent, een zwevende menubalk, en bovenaan Recent een begroeting met "Nieuw in jouw onderwerpen", privéberichten en Mijn onderwerpen
- Instelbaar app-icoon (twaalf varianten met de twee zeilen, dezelfde als op Android; standaard Klassiek): Instellingen → Uiterlijk → App-icoon
- Instellingen in vier groepen: Uiterlijk, Lezen, Schrijven, en Account en app
- Updatemelding: staat er een nieuwere versie in de App Store (volgens Apples openbare opzoekdienst, hooguit eens per uur), dan meldt de app dat bovenaan Recent, met "Bijwerken" naar de App Store en "Later". Bekijken in een testversie: start de app met het argument `-zfFakeUpdate`
- iPad: een leeskolom van ongeveer 66 tekens per regel met een grotere letter; liggend een bredere kolom en een nog iets grotere letter

## Bouwen
Nodig: een Mac met **Xcode** (16 of nieuwer) en [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen                 # maakt Zeilersforum.xcodeproj uit project.yml
open Zeilersforum.xcodeproj
```

Kies in Xcode bij *Signing & Capabilities* je team, en daarna een simulator of je eigen iPhone. De app werkt vanaf iOS 17.

Op je eigen iPhone of iPad zetten kan ook zonder Xcode te openen:

```bash
scripts/installeer-op-ipad.sh
```

Het script bouwt een testversie, ondertekend door het team van de vereniging Zeilersforum.nl, en installeert en start hem op het aangesloten toestel. Daarvoor moet het account van de vereniging in Xcode staan (Settings → Apple Accounts). Met `ZF_TEAM=...` gebruik je een ander team.

- Bundle-ID `nl.zeilersforum.app` (App Store), `nl.zeilersforum.app.test` (testversie via het script)
- SwiftUI, iOS 17+, iPhone en iPad
- [SwiftSoup](https://github.com/scinfu/SwiftSoup) (MIT) voor het lezen van de HTML, net als jsoup in de Android-app

## Controleren zonder Xcode
Het deel dat met het forum praat, is een los Swift-pakket. Dat bouwt en controleert ook met alleen de Command Line Tools:

```bash
cd ZeilersforumKit
swift run zfcheck --fetch   # haalt voorbeeldpagina's (als gast) op naar Fixtures/ en controleert de parser
swift run zfcheck           # controleert met de opgeslagen pagina's
swift run zfcheck --live    # controleert met de echte site, zonder iets op te slaan
```

De opgeslagen pagina's staan niet in git, omdat het inhoud van het forum is.

`scripts/check-app.sh` compileert de schermen als Mac-programma, om fouten te vinden zonder Xcode. De paar iOS-specifieke delen (het berichtveld en het verkleinen van foto's) controleert alleen Xcode.

## Code
| Map / bestand | Inhoud |
|---|---|
| `ZeilersforumKit/Sources/ZeilersforumKit/ForumParser.swift` | Alles wat afhangt van de HTML-opbouw van de site (Joomla + Kunena, template blue_eagle). Overgenomen van `ForumParser.kt`; houd ze gelijk |
| `ZeilersforumKit/Sources/ZeilersforumKit/ForumClient.swift` | Pagina's ophalen (alleen het forumgedeelte, `tmpl=component`), inloggen (Community Builder), reageren, bijlagen, voorbeeld, privéberichten. Overgenomen van `ForumRepository.kt` |
| `ZeilersforumKit/Sources/ZeilersforumKit/Models.swift` | Onderwerpen, berichten en de blokken van een bericht (tekst, foto, citaat, spoiler, video) |
| `ZeilersforumKit/Sources/ZeilersforumKit/ForumText.swift` | Tekst klaarmaken voor het forum: emoji naar smileys of weglaten (gelijk aan `ForumText.kt`) |
| `ZeilersforumKit/Sources/ZeilersforumKit/Storage.swift` | Sleutelhanger, cookies bewaren, bewaarde pagina's |
| `ZeilersforumKit/Sources/ZeilersforumKit/BBCode.swift` | De opmaakknoppen (gelijk aan `BbEditor.kt`) |
| `ZeilersforumKit/Sources/ZeilersforumKit/RichText.swift` | HTML van een bericht naar opgemaakte tekst |
| `Zeilersforum/Sources/` | De schermen (SwiftUI) |

Verandert de website, dan hoeft meestal alleen `ForumParser.swift` aangepast te worden, en in de Android-app `ForumParser.kt`.

## Licentie
Copyright © 2026 Koen Willems

De code van deze app valt onder de [Mozilla Public License 2.0](LICENSE) (MPL-2.0). Je mag hem gebruiken, aanpassen en verspreiden, ook via de App Store. Wie bestanden van deze app aanpast en verspreidt, moet die aangepaste bestanden ook onder de MPL-2.0 en met broncode beschikbaar maken. De software wordt geleverd zonder enige garantie.

De app-iconen komen uit `art/iconen/` (dezelfde ontwerpen als in de Android-app) en worden gemaakt met `scripts/maak-iconen.sh`; de twee gestileerde zeilen daarin komen uit het logo van het forum. De naam **Zeilersforum**, het logo van het forum en de inhoud van [zeilersforum.nl](https://zeilersforum.nl) zijn van het forum en vallen niet onder de licentie.

SwiftSoup valt onder de MIT-licentie.
