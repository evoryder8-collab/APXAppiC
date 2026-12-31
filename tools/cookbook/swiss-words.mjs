// Writes the Swiss texts of the cookbook, the guide and the tips from the German ones: standard German as it is
// printed in Switzerland. Run it whenever a German text changed, then read the new lines in the three de-CH.json:
// node tools/cookbook/swiss-words.mjs
import assert from 'node:assert/strict'
import { readFileSync, writeFileSync } from 'node:fs'

const shared = new URL('../../shared/', import.meta.url)
const read = (path) => readFileSync(new URL(path, shared), 'utf8')
/** What a dish is made of, by its id. A food is made of itself. */
const madeOf = new Map([
  ...Object.keys(JSON.parse(read('cookbook/foods.json'))).map((food) => [food, [food]]),
  ...JSON.parse(read('cookbook/dishes.json')).map((dish) => [dish.id, dish.foods.map(([food]) => food)]),
])

/** A noun on its own and as the end of a longer word: Hähnchen, Grillhähnchen. */
const noun = (german, swiss) => [
  [new RegExp(german, 'g'), swiss],
  [new RegExp(`(?<=[a-zäöüéA-Z])${german[0].toLowerCase()}${german.slice(1)}`, 'g'), swiss[0].toLowerCase() + swiss.slice(1)],
]

/** The order counts: the longer word comes first. ß is already ss here. */
const WORDS = [
  // Meat and fish
  ...noun('Hähnchenhack\\b', 'Poulethackfleisch'), ...noun('Hähnchenkeule', 'Pouletschenkel'), ...noun('Hähnchen', 'Poulet'),
  ...noun('Hühnerbrühe', 'Hühnerbouillon'), ...noun('Putenkeule', 'Trutenschenkel'), ...noun('Pute', 'Trute'),
  ...noun('Lammkeule', 'Lammgigot'),
  ...noun('Kasseler', 'Rippli'), ...noun('Schweinenacken', 'Schweinshals'), ...noun('Schweinerücken', 'Schweinsnierstück'),
  [/Schweine(?=[a-zäöü])(?!fleisch|schmalz|krusten)/g, 'Schweins'], [/Rinder(?=[a-zäöü])/g, 'Rinds'],
  [/(?<=Rinds|Schweins|Truten|Lamm|Kalbs)hack\b/g, 'hackfleisch'],
  [/Hackfrikadellen/g, 'Hacktätschli'], [/(?<=[a-zäöü])frikadellen/g, 'tätschli'], [/Frikadellen/g, 'Hacktätschli'],
  [/Wiener Würstchen/g, 'Wienerli'], ...noun('Würstchen', 'Würstli'), ...noun('Kochschinken', 'Hinterschinken'),
  ...noun('Hüftsteak', 'Huftsteak'), ...noun('Lammrücken', 'Lammnierstück'), [/\bBarschfilet/g, 'Eglifilet'],
  ...noun('Garnele', 'Crevette'), [/^Stremellachs/, 'Heiss geräucherter Lachs'],
  // Vegetables and fruit
  [/(?<=geriebene|eingelegte)r Karotte\b/g, 'n Rüebli'], ...noun('Karotten?', 'Rüebli'), ...noun('Zucchini', 'Zucchetti'),
  [/Rote-Bete-(?=\p{Lu}\p{Ll}+-)/gu, 'Randen-'], [/Rote-Bete-(\p{Lu})/gu, (_, letter) => `Randen${letter.toLowerCase()}`],
  [/Roter? Bete/g, 'Randen'], ...noun('Feldsalat', 'Nüsslisalat'),
  ...noun('Grünkohl', 'Federkohl'), ...noun('Wirsing', 'Wirz'), ...noun('Krautsalat', 'Kabissalat'), ...noun('Krautwickel', 'Kabiswickel'),
  [/\bKohl(?!rabi|en)/g, 'Kabis'], [/(?<=[Ww]eiss|[Rr]ot|[Ss]chmor|[Rr]ahm)kohl/g, 'kabis'],
  [/Steckrüben(?=eintopf|sticks)/g, 'Bodenkohlrabi'], ...noun('Steckrüben?', 'Bodenkohlrabi'),
  ...noun('Zuckerschoten', 'Kefen'), ...noun('Frühlingszwiebel', 'Bundzwiebel'), ...noun('Brokkoli', 'Broccoli'),
  ...noun('Radieschen', 'Radiesli'), ...noun('Staudensellerie', 'Stangensellerie'), ...noun('Pfifferling', 'Eierschwämm'),
  [/grünem Spargel/g, 'grünen Spargeln'], [/Weisser Spargel/g, 'Weisse Spargeln'], [/\bSpargel\b/g, 'Spargeln'],
  [/[Dd]icken? Bohnen/g, 'Saubohnen'], ...noun('Pellkartoffeln?', 'Gschwellti'), ...noun('Gewürzgurke', 'Essiggurke'),
  ...noun('Blaubeer', 'Heidelbeer'), ...noun('Maronen', 'Marroni'), ...noun('Trockenpflaumen', 'Dörrpflaumen'),
  [/Obstsalat/g, 'Fruchtsalat'], [/gemischtes Obst/g, 'gemischte Früchte'], [/(?<=\bmit [^:.]*)\bObst\b/g, 'Früchten'], [/\bObst/g, 'Früchte'],
  ...noun('Waln(?=[uü]ss)', 'Baumn'),
  // Milk, bread and the rest of the shop
  [/[Ss]aurer Sahne/g, 'Sauerrahm'], ...noun('Sahne', 'Rahm'), [/\bNaturjoghurts/g, 'Joghurts nature'], [/\bNaturjoghurt/g, 'Joghurt nature'], ...noun('Marmelade', 'Konfitüre'),
  // Joghurt is neuter: das Joghurt, griechisches Joghurt.
  [/(?<=\b(?:[Gg]riechisch|[Dd]ick|[Kk]alt|[Aa]bgetropft|gesüsst))er(?= \p{L}*[Jj]oghurt\b)/gu, 'es'], [/kalten (?=Joghurt)/g, 'kaltes '],
  [/\bin den (?=Joghurt)/g, 'ins '], [/\bauf den (?=Joghurt)/g, 'aufs '], [/Der neue (?=Proteinjoghurt)/g, 'Das neue '],
  ...noun('Müsli', 'Müesli'), ...noun('Brötchen', 'Brötli'), ...noun('Kartoffelpüree', 'Kartoffelstock'),
  [/(?<=[a-z])puffer\b/g, 'küchlein'], ...noun('Spätzle', 'Spätzli'), ...noun('Hörnchennudeln', 'Hörnli'), ...noun('Mürbeteig', 'Kuchenteig'),
  ...noun('Baiser', 'Meringue'), ...noun('Speisestärke', 'Maisstärke'), ...noun('Ofenpommes', 'Ofenfrites'), ...noun('Tomatenmark', 'Tomatenpüree'), ...noun('Perlgraupen', 'Rollgerste'),
  ...noun('Graupensuppe', 'Gerstensuppe'), ...noun('Graupen', 'Rollgerste'), [/Haferkekse(n?)/g, (_, n) => (n ? 'Hafercrackern' : 'Hafercracker')], ...noun('Keksen?', 'Guetzli'), ...noun('Brühe', 'Bouillon'),
  ...noun('Brüh(?=pulver|würfel)', 'Bouillon'), ...noun('Sosse', 'Sauce'), [/Zartbitterschokolade/g, 'dunkler Schokolade'],
  // The kitchen and the day
  [/süsssauer/g, 'süss-sauer'], [/süsssaur/g, 'süss-saur'], [/\b([Gg])egrillt/g, (_, letter) => `${letter}rilliert`], [/\bGrillen\b/g, 'Grillieren'], [/\bgrill\b/g, 'grillier'],
  [/zum Spülen/g, 'zum Abwaschen'], [/einmal spülen/g, 'einmal abwaschen'], [/\bMüll\b/g, 'Abfall'],
  ...noun('Abendessen', 'Nachtessen'), ...noun('Essensplan', 'Menüplan'), ...noun('Sprudelwasser', 'Mineralwasser'), [/\bOma\b/g, 'Grossmutter'],
  // What the Swiss app writes on its buttons
  [/«Wechseln»/g, '«Wechsle»'], [/«Nicht jetzt»/g, '«Nöd jetzt»'], [/«Einfach»/g, '«Eifach»'], [/«Erfassen»/g, '«Erfasse»'],
  [/Ja, erfassen\.»/g, 'Ja, erfasse.»'], [/«Als Nächstes»/g, '«Als Nächschts»'],
]

/** Words that hang on what is in the dish. Without a dish (tips, guide) the first sense counts. */
const PEPPERS = ['pepper', 'poblano', 'red_pepper_jar', 'roasted_pepper_jar']
const FOOD_WORDS = [
  // Paprika is the spice in Switzerland, the vegetable is called Peperoni.
  { when: (foods) => PEPPERS.some((food) => foods.includes(food)), words: noun('Paprika(?!pulver|butter|poulet|-Fischsuppe)', 'Peperoni') },
  // Tinned tuna is Thon. The fresh fish keeps its name.
  { when: (foods) => !foods.includes('tuna_raw'), words: noun('Thunfisch', 'Thon') },
  // Nudeln are ribbon noodles, or Asian ones. Italian pasta is Teigwaren.
  { when: (foods) => foods.includes('pasta_dry'), words: [[/(?<!Dünne )\bNudel(?:n\b|(?=salat|auflauf|omelett|-Bohnen))/g, 'Teigwaren']] },
]

/** Whole texts that need another word order, another gender or the name people really use. German first. */
const TEXTS = new Map(Object.entries({
  'Saure Sahne 15 %': 'Saurer Halbrahm 15 %',
  'Sahne 25 %': 'Halbrahm 25 %',
  Zartbitterschokolade: 'Dunkle Schokolade',
  Rinderschnitzel: 'Rindsplätzli',
  Schweineschnitzel: 'Schweinsplätzli',
  Kalbsschnitzel: 'Kalbsplätzli',
  Rindergulasch: 'Rindsragout',
  Kalbsgulasch: 'Kalbsragout',
  Lammgulasch: 'Lammragout',
  'Suppenfleisch vom Rind': 'Siedfleisch',
  'Gekochtes Rindfleisch': 'Siedfleisch, gekocht',
  'Gekochtes Rindfleisch, mager': 'Siedfleisch, gekocht und mager',
  Rinderbeinscheibe: 'Rindshaxe',
  Frühstücksspeck: 'Bratspeck',
  'Quark 20 %': 'Halbfettquark',
  Dickmilch: 'Sauermilch',
  Weizenmehl: 'Weissmehl',
  Mischbrot: 'Ruchbrot',
  'Tomaten aus der Dose': 'Pelati aus der Dose',
  'Backofen-Pommes, tiefgekühlt': 'Ofenfrites, tiefgekühlt',
  'Backofen-Pommes, gebacken': 'Ofenfrites, gebacken',
  'Kartoffelchips, nur gesalzen': 'Pommes Chips, nur gesalzen',
  'Weiße Rübe': 'Räbe',
  'Weiße Rübe, gekocht': 'Räbe, gekocht',
  'Weiße Rüben, eingelegt': 'Räben, eingelegt',
  'Schweizer Birnbrot': 'Birnbrot',
  'Coquillettes: kleine Nudeln mit Schinken, Erbsen und Käse': 'Coquillettes: kleine Hörnli mit Schinken, Erbsen und Käse',
  'Raclette mit Kartoffeln und eingelegten Gurken': 'Raclette mit Gschwellti und Essiggurken',
  'Hackfleisch mit Hörnchennudeln und Apfelmus': 'Ghackets mit Hörnli und Apfelmus',
  'Hackfleisch kräftig anbraten, Nudeln kochen, Apfelmus öffnen.': 'Das Ghackte kräftig anbraten, Hörnli kochen, Apfelmus öffnen.',
  'Heiße Maronen': 'Heissi Marroni',
  'Vermicelles aus Maronen auf Vanillequark': 'Vermicelles auf Vanillequark',
  'Schweizer Birnbrot mit Nüssen, dazu ein Glas Milch': 'Birnbrot mit Nüssen, dazu ein Glas Milch',
  'Glarner Zigerbrot: Roggenbrot mit Schabzigerquark und Radieschen': 'Glarner Zigerbrüt: Roggenbrot mit Schabzigerquark und Radiesli',
  'Kalte Ovomaltine mit Banane': 'Kalte Ovi mit Banane',
  'Schnelle Polenta mit Tessiner Luganighe, Zwiebel und Borlottibohnen': 'Schnelle Polenta mit Luganighe, Zwiebel und Borlottibohnen',
  'Saure Kalbsleber mit Kartoffeln und grünen Bohnen': 'Suuri Läberli vom Kalb mit Kartoffeln und grünen Bohnen',
  'Schweizer Apfelwähe mit Ei-Quark-Guss und Haselnüssen': 'Apfelwähe mit Ei-Quark-Guss und Haselnüssen',
  'Schweizer Käsewähe mit großem gemischtem Salat': 'Käsewähe mit grossem gemischtem Salat',
  'Schweizer Gemüsewähe mit Brokkoli, Lauch, Ei und Käse': 'Gemüsewähe mit Broccoli, Lauch, Ei und Käse',
  'Felchenfilet auf Karotten-Kartoffel-Stampf mit Dill': 'Felchenfilet auf Rüebli-Kartoffelstock mit Dill',
  'Safranrisotto mit Tessiner Luganighe, Erbsen und Pilzen': 'Safranrisotto mit Luganighe, Erbsen und Pilzen',
  'Spatz: Schweizer Armee-Eintopf mit Rind, Kohl und Karotten': 'Spatz aus der Gamelle: Eintopf mit Rindfleisch, Kabis und Rüebli',
  'Lammragout mit Quitten, Trockenpflaumen und Safran, Kartoffeln': 'Lammvoressen mit Quitten, Dörrpflaumen und Safran, Kartoffeln',
  'Schweizer Rinderragout mit Karotten, Sellerie und Polenta': 'Rindsvoressen mit Rüebli, Sellerie und Polenta',
  'Fleischvögel: gefüllte Rinderröllchen mit Kartoffelpüree': 'Fleischvögel mit Kartoffelstock',
  'Rinderschmorbraten in Merlot mit Polenta und Karotten': 'Brasato al Merlot: geschmortes Rindfleisch mit Polenta und Rüebli',
  'In der trockenen Pfanne rösten': 'In der trockenen Bratpfanne rösten',
  'In der Pfanne rühren, bis alles gestockt ist': 'In der Bratpfanne rühren, bis alles gestockt ist',
  'Wasser im Topf aufkochen, darübergießen, Deckel drauf': 'Wasser in der Pfanne aufkochen, darübergiessen, Deckel drauf',
  'Mit einem Schuss Wasser in der Pfanne aufwärmen, Deckel drauf': 'Mit einem Schuss Wasser in der Bratpfanne aufwärmen, Deckel drauf',
  'Mit einem Schuss Wasser im Topf garen, Deckel drauf': 'Mit einem Schuss Wasser in der Pfanne garen, Deckel drauf',
  'Im Topf mit Deckel aufpoppen lassen, ab und zu rütteln': 'In der Pfanne mit Deckel aufpoppen lassen, ab und zu rütteln',
  'Es ist in der Pfanne': 'Es ist in der Bratpfanne',
  'Es ist im Topf': 'Es ist in der Pfanne',
  'Rühr einen Löffel Mehl in den kalten Joghurt, bevor er in den Ofen kommt. So bleibt er glatt.': 'Rühr einen Löffel Mehl in das kalte Joghurt, bevor es in den Ofen kommt. So bleibt es glatt.',
  'Etwas Kaltes neben den Linsen macht den Teller rund. Joghurt, wenn du ihn isst, sonst Gurke und Zitrone.': 'Etwas Kaltes neben den Linsen macht den Teller rund. Joghurt, wenn du es isst, sonst Gurke und Zitrone.',
  'Schwarzer Essig macht kalte Nudeln wach. Probier das, bevor du mehr Sojasoße nimmst.': 'Schwarzer Essig macht kalte Nudeln wach. Probier das, bevor du mehr Sojasauce nimmst.',
  'Couscous mit kochendem Wasser und Nudeln mit Thunfisch machen beide 11 Minuten Arbeit. Der Couscous braucht keinen Topf und bekommt 78 Punkte. Bei den Nudeln spülst du Topf und Pfanne, das gibt 67. Für die Uhr ist beides gleich. Für deinen Abend nicht.': 'Couscous mit kochendem Wasser und Teigwaren mit Thon machen beide 11 Minuten Arbeit. Der Couscous braucht keine Pfanne und bekommt 78 Punkte. Bei den Teigwaren wäschst du zwei Pfannen ab, das gibt 67. Für die Uhr ist beides gleich. Für deinen Abend nicht.',
}))

const unused = new Set(TEXTS.keys())
function swiss(german, foods) {
  if (TEXTS.has(german)) {
    unused.delete(german)
    return TEXTS.get(german)
  }
  const words = [...WORDS, ...FOOD_WORDS.filter(({ when }) => !foods || when(foods)).flatMap((rule) => rule.words)]
  const plain = german.replaceAll('ß', 'ss').replaceAll('„', '«').replaceAll('“', '»').replace(/(\d)\.(?=\d{3}\b)/g, '$1')
  return words.reduce((text, [from, to]) => text.replace(from, to), plain)
}

// The word list must not eat into other words or mix up two senses.
assert.equal(swiss('Weißfisch Müllerin mit Blumenkohl', []), 'Weissfisch Müllerin mit Blumenkohl')
assert.equal(swiss('Hähnchen mit Paprika', ['pepper']), 'Poulet mit Peperoni')
assert.equal(swiss('Grünkohl mit Paprika', ['paprika']), 'Federkohl mit Paprika')
assert.equal(swiss('Dicker Joghurt mit rohem Thunfisch', ['tuna_raw']), 'Dickes Joghurt mit rohem Thunfisch')

/** Pasted recipes come from Germany too, so in Switzerland a food goes by its German names as well: Rüebli and Karotten. */
function recipeWords({ foods }) {
  const { foods: german, recipe: { also, ...said } } = JSON.parse(read('cookbook/names/de.json')), book = JSON.parse(read('cookbook/foods.json'))
  const names = Object.entries(german).flatMap(([food, name]) => {
    // "Hähnchen, mariniert und gegrillt" does not go by "Hähnchen", which may be anything, and "Hähnchenbrust, roh" does.
    const own = foods[food].split(/[,(]/)[0].trim(), whole = ['raw', 'dry'].includes(book[food].state) ? name.split(/[,(]/)[0].trim() : /[,(]/.test(name) ? [] : name
    const called = [whole, ...also[food]?.split(', ') ?? []].flat().flatMap((each) => [each.replaceAll('ß', 'ss'), swiss(each, [food])])
    return [[food, [...new Set(called)].filter((each) => each !== own).join(', ')]]
  }).filter(([, called]) => called)
  const words = Object.fromEntries(Object.entries(said).map(([kind, list]) => [kind, typeof list === 'string' ? list.replaceAll('ß', 'ss') : list]))
  return `"recipe": ${JSON.stringify({ ...words, also: Object.fromEntries(names) }, null, 1).replace(/^ +/gm, '')}\n}\n`
}

for (const folder of ['cookbook/names', 'guide', 'cookbook/advantage']) {
  // Only the texts change, so the file keeps the shape and the order of the German one.
  let key
  const file = read(`${folder}/de.json`).replace(/("(?:[^"\\]|\\.)*")(\s*:)?/g, (all, text, colon) => {
    if (!colon) return JSON.stringify(swiss(JSON.parse(text), madeOf.get(key)))
    key = JSON.parse(text)
    return all
  })
  const left = file.match(/.*[ß„“].*/)
  if (left) throw new Error(`${folder}: still German: ${left[0]}`)
  const words = JSON.parse(file)
  writeFileSync(new URL(`${folder}/de-CH.json`, shared), words.recipe ? file.slice(0, file.lastIndexOf('"recipe":')) + recipeWords(words) : file)
}
if (unused.size) console.warn('No longer in the German texts, take them out or write them again:', [...unused])
