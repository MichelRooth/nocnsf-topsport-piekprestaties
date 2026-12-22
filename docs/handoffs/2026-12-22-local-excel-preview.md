# Overdracht — lokale Excel-preview

## Wijzigingen

- Op expliciet verzoek is `scripts/generate-piekprestatie-preview.ps1`
  toegevoegd. Het script accepteert een `.xlsx`-pad via `-InputPath` en een
  optioneel HTML-uitvoerpad via `-OutputPath`.
- De preview is een apart lokaal HTML-bestand in `output/`. De bestaande
  fictieve app in `index.html` en `src/app.js` is niet aangepast.
- De preview ondersteunt zoeken op sporter, filters op discipline en
  `CompetitionSet`, meerdere geselecteerde jaren en sorteren op Sporter,
  Piekprestatie, Rank, CompetitieSet, Jaar, Sport en Discipline.
- De filterindicator gebruikt een normale neerwaartse caret. Tekencodering van
  filter- en sorteerteksten is hersteld.
- `.gitignore` sluit Excelbestanden direct onder `data/` en bestanden onder
  `output/` uit van Git.

## Berekening en gebruik

- De generator verwacht op het eerste werkblad de kolommen `Person`,
  `CompetitionSet`, `Year`, `Sport`, `Discipline` en `Rank`.
- Rijen zonder numerieke `Rank` of zonder persoon/discipline komen niet in de
  preview.
- Na filterselectie wordt `Piekprestatie` per persoon en discipline berekend.
  Gelijke rangen delen een nummer; daaropvolgende nummers worden overgeslagen.
- De opdracht en beperkingen staan in de README onder **Losse preview van een
  Excelbestand**.

## Controle en beperking

- De generator is uitgevoerd met het expliciet opgegeven lokale werkboek; de
  preview is opnieuw gegenereerd. Het bronbestand is niet gewijzigd.
- Er zijn geen geautomatiseerde tests uitgevoerd.
- Dit is een afzonderlijke lokale previewroute. De reguliere webapp en tests
  blijven fictief-only; deze wijziging bouwt geen algemene bestandsimport in de
  app.
