/** Stand-in for the food tags `red processed whole oily sweet ultra fruit`, for `pack`, `pure` and `mood`, each until the real
 * one is in shared/cookbook. Guessed from the food keys, good enough to try the engine and never shipped. */
const RED = /beef|veal|pork|lamb|goat|calf|sirloin|flank|strip_raw|skirt|reindeer|moose|venison|merguez|chorizo|ham|bacon|salami|sausage|sucuk|wienerli|kasseler|char_siu|lard|cha_lua|corned|pastirma|bresaola|luganighe|jamon|mortadella/
const PROCESSED = /ham|sausage|salami|chorizo|sucuk|wienerli|bacon|bresaola|dried_beef|pastirma|turkey_sliced|jamon|mortadella|corned|kasseler|cha_lua|luganighe|saucisson|gammon|liver_paste|merguez|pudding|haggis|duck_smoked|cold/
const WHOLE = /whole|rugbrod|rye|oat|bulgur|quinoa|buckwheat|barley|millet|injera|fonio|spelt|brown|freekeh|teff|soba|corn_tortilla|crispbread|muesli|dark/
const OILY = /salmon|sardine|mackerel|herring|trout|sill|matjes|kipper|eel|anchovy|ikura|bonito|yellowtail|pilchard|milkfish|sprat/
const SWEET = /sugar|honey|jam|syrup|ketchup|chutney|chocolate|halva|dulce|kecap_manis|mirin|bbq|compote|jelly|molasses|condensed|plum_butter|sweet_sauce|nutella|cake|cookie|gruetze|marmalade|maple|piloncillo|jaggery|hoisin/
const ULTRA = /wienerli|sausage|ham$|turkey_sliced|turkey_ham|ketchup|mayo|ramen|surimi|kamaboko|chikuwa|cheese_spread|plant_|protein_powder|meatball_shop|nutella|curry_roux|fish_ball|dumplings|baozi/
const FRUIT = /apple(?!_cider)|berr|banana|^fig|mango(?!_)|papaya|pear|orange|pineapple|kiwi|grape|melon(?!_c)|passion|guava|peach|date|pomegranate|apricot|raisin|quince|plum(?!_butter)|cherr|lychee|starfruit|pomelo|persimmon|mandarin|prune|jackfruit$|acai/
const NOT_VEG = /bean(?!s?prout|_sprout|greenbean)|lentil(?!_sprout)|chickpea|chana|dal_|moong|mung|pea_dry|pea_soup|hummus|falafel|fava|soybean|edamame|lupin|sattu|besan|blackeye|kidney|pinto|refried|barbunya|split_peas|chestnut|shirataki|raisin|olives|avocado|tomato_paste|zha_cai|urad|garlic$/
const TIN = /_tin|pelati|passata|can$/
const PACKS = [[/yog|greek|quark|skyr|kvarg|soy_yog|kefir|labneh/, 500, 5], [/cottage|ricotta|cream_cheese|sourcream|creme|^cream|coconut_milk|coconut_cream/, 200, 4],
  [/feta|mozzarella|halloumi|cheddar|gouda|paneer|parmesan|telemea|sirene|manchego|tofu/, 200, 7], [/cabbage|savoy/, 800, 10], [/coriander|parsley|mint|dill|basil/, 25, 5]]
const IMPURE = /rot_|rotisserie|shop|smoked|broth|bouillon|stock|sauce|bread|baguette|pita|tortilla|naan|roti|lavash|toast|bun|pouch|_low|light|frozen_|paste|cream|sugar|ketchup|mayo|mustard|jar|pickle|gherkin|simit|noodle|ramen|curry_|dried_beef|surimi|vinegar_|jam|^oil$|sunflower|chocolate|cake|cookie|soy_yog|feta|raw_sausage|liver|swordfish|sprout|shrimp_paste|gochujang|miso|sriracha|tempura|crisp|cracker|powder|beer|wine|sake|mirin|alcohol|finger|roll|pretzel|pudding|bacon|soup|kaviar|sill$|matjes|inkokt|herring|klosse|hangikjot|hardfiskur|rugbrod|brunost|pumpernickel|_tom$|fries|choc|gnocchi|ravioli|tortellini|pizza|puff|filo|granola|muesli|cornflakes|weetabix|strudel|saltine|cracker|rusk|bagel|muffin|crumpet|wrap|wonton|gyoza|panko|dough|goat_|blue_cheese|gorgonzola|roquefort|vacherin|queso|chorizo|merguez|cig_kofte|stuffed_|gravad|kipper|salted_egg|char_siu|duck_roast|pidan|bakso|kani|satsumaage|fishballs|roe|ikura|quorn|seitan|vegan_|pesto|salsa|ajvar|zacusca|pindjur|lutenica|remoulade|worcestershire|doubanjiang|tianmianjiang|umeboshi|takuan|zha_cai|misua|spaetzli|roesti|knoedel|maultaschen|meringue|sev$|papad|paratha|idli|dosa|injera|mochi|tteok|kimchi|_fried|soy_mince|baked_beans|refried|mushy_peas|malt_loaf|taco_shell|tostada|chicharon|hummus|orange_juice|raclette|cranberry_dried|chilli_oil|fish_pudding|lard/
const SOUP = /soup|broth|stew|congee|chowder|borscht|ciorb/i, GRILL = /grill|barbecue|skewer|kebab|steak/i, FRESH = /salad|bowl|raw|cold|wrap|roll|fresh/i

export function standIn(book, names) {
  const all = Object.values(book.foods), tagged = all.some((food) => food.tags.includes('red')), packed = all.some((food) => food.pack), known = all.some((food) => food.pure)
  const foods = Object.fromEntries(Object.entries(book.foods).map(([key, food]) => {
    const tags = tagged ? food.tags : guessTags(key, food), pack = packed ? food.pack : guessPack(key, food)
    const pure = known ? food.pure : !IMPURE.test(key) && !tags.some((tag) => ['processed', 'sweet', 'ultra', 'alcohol'].includes(tag))
    return [key, { ...food, tags, ...(pack && { pack }), ...(pure && { pure }) }]
  }))
  const dishes = book.dishes.some((dish) => dish.mood) ? book.dishes : book.dishes.map((dish) => ({ ...dish, mood: guessMood(dish, names[dish.id] ?? '') }))
  const kitchens = book.kitchens.some((kitchen) => kitchen.id === 'pure') ? book.kitchens
    : [{ id: 'pure', region: 'pure', light: ['#e9f7c8', '#7fd18b'], sides: ['potato', 'rice_cooked', 'banana', 'apple', 'orange', 'greek2', 'walnut', 'almond', 'edamame'] }, ...book.kitchens]
  return { ...book, foods, dishes, kitchens }
}

function guessTags(key, food) {
  const meat = food.tags.some((tag) => ['meat', 'beef', 'pork'].includes(tag)), fruit = FRUIT.test(key) && food.tags.includes('veg')
  const is = {
    fruit, red: meat && (RED.test(key) || food.tags.includes('beef') || food.tags.includes('pork')) && !/turkey|chicken/.test(key),
    processed: meat && PROCESSED.test(key) && food.state !== 'raw', whole: WHOLE.test(key) && food.kind === 'starch',
    oily: food.tags.includes('fish') && OILY.test(key) && food.kind === 'protein', sweet: SWEET.test(key), ultra: ULTRA.test(key),
  }
  return [...food.tags.filter((tag) => tag !== 'veg' || (!fruit && !NOT_VEG.test(key))), ...Object.keys(is).filter((tag) => is[tag])]
}

function guessPack(key, food) {
  if (TIN.test(key)) return { grams: food.unitGrams > 50 ? food.unitGrams : 240, days: 3 }
  const pack = PACKS.find(([name]) => name.test(key))
  return pack && { grams: pack[1], days: pack[2] }
}

function guessMood(dish, name) {
  if (dish.meal === 'breakfast' || dish.meal === 'snack') return dish.foods.some(([key, grams]) => (FRUIT.test(key) || SWEET.test(key)) && grams >= 10) ? 'sweet' : 'savoury'
  return SOUP.test(name) ? 'soup' : GRILL.test(name) ? 'grill' : FRESH.test(name) ? 'fresh' : 'hearty'
}
