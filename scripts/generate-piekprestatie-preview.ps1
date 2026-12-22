param(
    [Parameter(Mandatory = $true)]
    [string]$InputPath,
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Xml.Linq

$resolvedInput = (Resolve-Path -LiteralPath $InputPath).Path
if ([IO.Path]::GetExtension($resolvedInput) -ine '.xlsx') {
    throw 'InputPath must point to an .xlsx workbook.'
}

if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $baseName = [IO.Path]::GetFileNameWithoutExtension($resolvedInput)
    $safeName = [regex]::Replace($baseName, '[^a-zA-Z0-9._-]+', '_').Trim('_')
    $OutputPath = Join-Path 'output' "preview-piekprestaties-$safeName.html"
}

$resolvedOutput = [IO.Path]::GetFullPath($OutputPath)
$outputDirectory = [IO.Path]::GetDirectoryName($resolvedOutput)
New-Item -ItemType Directory -Force -Path $outputDirectory | Out-Null

$zip = [IO.Compression.ZipFile]::OpenRead($resolvedInput)
try {
    $ns = [System.Xml.Linq.XNamespace]::Get('http://schemas.openxmlformats.org/spreadsheetml/2006/main')
    $stringsEntry = $zip.GetEntry('xl/sharedStrings.xml')
    if ($null -eq $stringsEntry) { throw 'Workbook has no sharedStrings.xml.' }
    $reader = [IO.StreamReader]::new($stringsEntry.Open())
    try { $stringsXml = [System.Xml.Linq.XDocument]::Load($reader) } finally { $reader.Dispose() }
    $shared = [Collections.Generic.List[string]]::new()
    foreach ($si in $stringsXml.Root.Elements($ns + 'si')) { $shared.Add($si.Value) }

    $sheetEntry = $zip.GetEntry('xl/worksheets/sheet1.xml')
    if ($null -eq $sheetEntry) { throw 'Workbook has no first worksheet at xl/worksheets/sheet1.xml.' }
    $reader = [IO.StreamReader]::new($sheetEntry.Open())
    try { $sheetXml = [System.Xml.Linq.XDocument]::Load($reader) } finally { $reader.Dispose() }
    $sheetRows = @($sheetXml.Root.Element($ns + 'sheetData').Elements($ns + 'row'))
    if ($sheetRows.Count -lt 2) { throw 'The first worksheet does not contain a header and data rows.' }

    function Get-ColumnIndex([string]$address) {
        $number = 0
        foreach ($letter in ([regex]::Match($address, '^[A-Z]+')).Value.ToCharArray()) {
            $number = $number * 26 + ([int]$letter - 64)
        }
        return $number
    }
    function Get-CellValue($cell, $sharedStrings, $namespace) {
        $value = $cell.Element($namespace + 'v')
        if ($null -eq $value) {
            $inline = $cell.Element($namespace + 'is')
            if ($null -ne $inline) { return $inline.Value }
            return ''
        }
        if ($cell.Attribute('t') -and $cell.Attribute('t').Value -eq 's') {
            return $sharedStrings[[int]$value.Value]
        }
        return $value.Value
    }

    $columnNames = @{}
    foreach ($cell in $sheetRows[0].Elements($ns + 'c')) {
        $columnNames[(Get-ColumnIndex $cell.Attribute('r').Value)] = Get-CellValue $cell $shared $ns
    }
    $required = @('Person', 'CompetitionSet', 'Year', 'Sport', 'Discipline', 'Rank')
    foreach ($name in $required) {
        if (-not ($columnNames.Values -contains $name)) { throw "Required column missing: $name" }
    }
    $columnIndex = @{}
    foreach ($index in $columnNames.Keys) { $columnIndex[$columnNames[$index]] = [int]$index }

    $validRows = [Collections.Generic.List[object]]::new()
    $invalidRank = 0
    $missingIdentity = 0
    for ($rowIndex = 1; $rowIndex -lt $sheetRows.Count; $rowIndex++) {
        $values = @{}
        foreach ($cell in $sheetRows[$rowIndex].Elements($ns + 'c')) {
            $values[(Get-ColumnIndex $cell.Attribute('r').Value)] = Get-CellValue $cell $shared $ns
        }
        $person = [string]$values[$columnIndex['Person']]
        $discipline = [string]$values[$columnIndex['Discipline']]
        if ([string]::IsNullOrWhiteSpace($person) -or [string]::IsNullOrWhiteSpace($discipline)) {
            $missingIdentity++
            continue
        }
        $rank = 0.0
        $rankText = [string]$values[$columnIndex['Rank']]
        if (-not [double]::TryParse($rankText, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$rank)) {
            $invalidRank++
            continue
        }
        $year = 0
        [void][int]::TryParse([string]$values[$columnIndex['Year']], [ref]$year)
        $validRows.Add([pscustomobject]@{
            person = $person
            competitionSet = [string]$values[$columnIndex['CompetitionSet']]
            year = $year
            sport = [string]$values[$columnIndex['Sport']]
            discipline = $discipline
            rank = $rank
        })
    }
} finally {
    $zip.Dispose()
}

$json = ConvertTo-Json -InputObject $validRows.ToArray() -Depth 4 -Compress
$json = $json.Replace('</', '<\/')
$page = @'
<!doctype html>
<html lang="nl">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Lokale preview piekprestaties</title>
  <style>
    :root { color-scheme: light; font-family: system-ui, Segoe UI, sans-serif; color: #17212b; background: #f4f6f8; }
    body { margin: 0; } main { max-width: 1280px; margin: 32px auto; padding: 0 20px; }
    h1 { margin-bottom: 8px; } .intro { color: #4b5966; max-width: 900px; line-height: 1.5; }
    .filters { display: flex; flex-wrap: wrap; gap: 12px; margin: 24px 0 12px; }
    label { display: grid; gap: 5px; font-size: .9rem; font-weight: 600; }
    input, select { min-width: 180px; padding: 9px 10px; border: 1px solid #aeb9c4; border-radius: 6px; background: white; font: inherit; }
    .year-filter { display: grid; gap: 5px; min-width: 200px; font-size: .9rem; font-weight: 600; }
    .year-filter details { position: relative; font-weight: 400; }
    .year-filter summary { cursor: pointer; list-style: none; padding: 9px 32px 9px 10px; border: 1px solid #aeb9c4; border-radius: 6px; background: white; }
    .year-filter summary::-webkit-details-marker { display: none; }
    .year-filter summary::after { content: "\25BE"; position: absolute; right: 12px; }
    .year-options { position: absolute; z-index: 2; top: 100%; left: 0; display: grid; grid-template-columns: repeat(3, minmax(70px, 1fr)); gap: 4px 10px; min-width: 240px; max-height: 220px; overflow: auto; padding: 10px; border: 1px solid #aeb9c4; border-radius: 6px; background: white; box-shadow: 0 4px 12px #17212b22; }
    .year-options label { display: flex; align-items: center; gap: 6px; font-weight: 400; }
    .year-options input { min-width: 0; margin: 0; padding: 0; }
    #summary { margin: 14px 0; font-weight: 600; }
    .table-wrap { overflow: auto; max-height: 72vh; border: 1px solid #d5dce2; border-radius: 8px; background: white; }
    table { width: 100%; border-collapse: collapse; font-size: .92rem; }
    th, td { padding: 9px 12px; text-align: left; border-bottom: 1px solid #e6eaee; white-space: nowrap; }
    th { position: sticky; top: 0; background: #eaf0f5; z-index: 1; }
    .sort-button { padding: 0; border: 0; background: transparent; color: inherit; font: inherit; font-weight: 700; cursor: pointer; }
    .sort-button:hover, .sort-button:focus-visible { text-decoration: underline; }
    td.num { text-align: right; font-variant-numeric: tabular-nums; }
    .note { font-size: .88rem; color: #53616e; margin-top: 16px; }
  </style>
</head>
<body>
<main>
  <h1>Lokale preview piekprestaties</h1>
  <p class="intro">Piekprestatie wordt opnieuw genummerd na de filters, per persoon en discipline. Gelijke Rank-waarden delen een nummer; daaropvolgende nummers worden overgeslagen.</p>
  <div class="filters">
    <label>Sporter zoeken <input id="person" type="search" placeholder="Naam bevat&#8230;"></label>
    <label>Discipline <select id="discipline"><option value="">Alle disciplines</option></select></label>
    <label>CompetitieSet <select id="competition"><option value="">Alle waarden</option></select></label>
    <div class="year-filter">Jaar
      <details id="yearFilter"><summary id="yearSummary">Alle jaren</summary><div id="yearOptions" class="year-options"></div></details>
    </div>
  </div>
  <p id="summary" aria-live="polite"></p>
  <div class="table-wrap"><table><thead><tr>
    <th scope="col" aria-sort="ascending"><button class="sort-button" type="button" data-sort="person" data-label="Sporter">Sporter</button></th>
    <th scope="col" aria-sort="none"><button class="sort-button" type="button" data-sort="peak" data-label="Piekprestatie">Piekprestatie</button></th>
    <th scope="col" aria-sort="none"><button class="sort-button" type="button" data-sort="rank" data-label="Rank">Rank</button></th>
    <th scope="col" aria-sort="none"><button class="sort-button" type="button" data-sort="competitionSet" data-label="CompetitieSet">CompetitieSet</button></th>
    <th scope="col" aria-sort="none"><button class="sort-button" type="button" data-sort="year" data-label="Jaar">Jaar</button></th>
    <th scope="col" aria-sort="none"><button class="sort-button" type="button" data-sort="sport" data-label="Sport">Sport</button></th>
    <th scope="col" aria-sort="none"><button class="sort-button" type="button" data-sort="discipline" data-label="Discipline">Discipline</button></th>
  </tr></thead><tbody id="results"></tbody></table></div>
  <p class="note">Alleen rijen met numerieke Rank en ingevulde sporter en discipline staan in deze preview. Het bronbestand is niet gewijzigd.</p>
</main>
<script>
const sourceRows = __DATA__;
const fields = { person: document.querySelector('#person'), discipline: document.querySelector('#discipline'), competition: document.querySelector('#competition') };
const yearOptions = document.querySelector('#yearOptions');
const yearSummary = document.querySelector('#yearSummary');
let sortKey = 'person';
let sortDirection = 'asc';
function addOptions(select, values) { [...new Set(values.filter(Boolean))].sort((a,b) => String(a).localeCompare(String(b), 'nl')).forEach(value => { const option = document.createElement('option'); option.value = value; option.textContent = value; select.append(option); }); }
addOptions(fields.discipline, sourceRows.map(row => row.discipline));
addOptions(fields.competition, sourceRows.map(row => row.competitionSet));
function addYearCheckboxes() {
  [...new Set(sourceRows.map(row => row.year).filter(Boolean))].sort((a,b) => b-a).forEach(year => {
    const label = document.createElement('label');
    const checkbox = document.createElement('input');
    checkbox.type = 'checkbox'; checkbox.value = String(year);
    checkbox.addEventListener('change', render);
    label.append(checkbox, document.createTextNode(String(year)));
    yearOptions.append(label);
  });
}
addYearCheckboxes();
function updateSortButtons() {
  document.querySelectorAll('.sort-button').forEach(button => {
    const active = button.dataset.sort === sortKey;
    const header = button.closest('th');
    header.setAttribute('aria-sort', active ? (sortDirection === 'asc' ? 'ascending' : 'descending') : 'none');
    button.textContent = `${button.dataset.label}${active ? (sortDirection === 'asc' ? ' \u2191' : ' \u2193') : ''}`;
    button.setAttribute('aria-label', `Sorteer op ${button.dataset.label}${active ? (sortDirection === 'asc' ? ', oplopend' : ', aflopend') : ''}`);
  });
}
function render() {
  const search = fields.person.value.trim().toLocaleLowerCase('nl');
  const selectedYears = new Set([...yearOptions.querySelectorAll('input:checked')].map(input => input.value));
  yearSummary.textContent = selectedYears.size ? `${selectedYears.size} ${selectedYears.size === 1 ? 'jaar' : 'jaren'} geselecteerd` : 'Alle jaren';
  const rows = sourceRows.filter(row => (!search || row.person.toLocaleLowerCase('nl').includes(search)) && (!fields.discipline.value || row.discipline === fields.discipline.value) && (!fields.competition.value || row.competitionSet === fields.competition.value) && (!selectedYears.size || selectedYears.has(String(row.year))));
  const groups = new Map();
  for (const row of rows) { const key = `${row.person}\u001f${row.discipline}`; if (!groups.has(key)) groups.set(key, []); groups.get(key).push(row); }
  const numbered = [];
  for (const group of groups.values()) {
    group.sort((a,b) => a.rank-b.rank || b.year-a.year || a.competitionSet.localeCompare(b.competitionSet, 'nl'));
    let previousRank; let peak = 0;
    group.forEach((row, index) => { if (index === 0 || row.rank !== previousRank) peak = index + 1; previousRank = row.rank; numbered.push({...row, peak}); });
  }
  numbered.sort((a,b) => a.person.localeCompare(b.person, 'nl') || a.discipline.localeCompare(b.discipline, 'nl') || a.peak-b.peak || b.year-a.year || a.competitionSet.localeCompare(b.competitionSet, 'nl'));
  const baseOrder = new Map(numbered.map((row, index) => [row, index]));
  numbered.sort((a,b) => {
    const left = a[sortKey]; const right = b[sortKey];
    const comparison = typeof left === 'number' ? left-right : String(left).localeCompare(String(right), 'nl');
    return comparison * (sortDirection === 'desc' ? -1 : 1) || baseOrder.get(a)-baseOrder.get(b);
  });
  const body = document.querySelector('#results'); body.replaceChildren();
  const shown = numbered.slice(0, 500);
  for (const row of shown) { const tr = document.createElement('tr'); for (const [value, numeric] of [[row.person,false],[row.peak,true],[row.rank,true],[row.competitionSet,false],[row.year,true],[row.sport,false],[row.discipline,false]]) { const td = document.createElement('td'); td.textContent = String(value); if (numeric) td.className = 'num'; tr.append(td); } body.append(tr); }
  document.querySelector('#summary').textContent = `${numbered.length.toLocaleString('nl-NL')} prestaties na filters${numbered.length > shown.length ? ` \u2014 eerste ${shown.length} getoond` : ''}`;
}
Object.values(fields).forEach(field => field.addEventListener(field === fields.person ? 'input' : 'change', render));
document.querySelectorAll('.sort-button').forEach(button => button.addEventListener('click', () => {
  if (sortKey === button.dataset.sort) sortDirection = sortDirection === 'asc' ? 'desc' : 'asc';
  else { sortKey = button.dataset.sort; sortDirection = 'asc'; }
  updateSortButtons();
  render();
}));
updateSortButtons();
render();
</script>
</body>
</html>
'@
$page = $page.Replace('__DATA__', $json)
[IO.File]::WriteAllText($resolvedOutput, $page, [Text.UTF8Encoding]::new($false))

Write-Output "Preview: $resolvedOutput"
Write-Output "Rows included: $($validRows.Count); non-numeric Rank excluded: $invalidRank; missing Person/Discipline excluded: $missingIdentity"
