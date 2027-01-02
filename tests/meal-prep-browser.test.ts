import { after, before, describe, it } from 'node:test'
import assert from 'node:assert/strict'
import type { Page } from '@playwright/test'
import { dayName, weekday } from '../src/components/plan/dayWords.ts'
import { FLOW_WORDS } from '../src/components/plan/flowWords.ts'
import { PREP_WORDS } from '../src/components/plan/prepWords.ts'
import { SIMPLE_WORDS } from '../src/components/plan/simpleWords.ts'
import { PLATE_WORDS } from '../src/components/plan/words.ts'
import type { IntroLanguage } from '../src/lib/introLanguage.ts'
import { addDays } from '../src/lib/cookbook/numbers.ts'
import { cooling } from '../src/lib/cookbook/prep.ts'
import type { MealPlan } from '../src/lib/cookbook/types.ts'
import { book, email, planBackend, plannedWeek, read } from './fixtures/mealPlan.ts'
import { startWebsite, stopTime, TODAY, type Backend, type Website } from './fixtures/website.ts'

// Six dinners from one pot, from the choice to the count on the Simple page, and the simple plate that follows into every kitchen.
const words = PREP_WORDS.en, flow = FLOW_WORDS.en, whole = { ...book, keeping: read('keeping'), simple: read('simple') }

describe('meal prep and the simple plate', () => {
  let site: Website
  before(async () => { site = await startWebsite() })
  after(() => site.close())

  const open = async (backend: Backend, options: Parameters<Website['open']>[1] = {}) => {
    const page = await site.open(backend, { email, hash: '/meal-plan', ...options }), errors: string[] = []
    page.setDefaultTimeout(30_000)
    page.on('pageerror', ({ message }) => errors.push(message))
    // The test website serves no files of public/.
    await page.route('**/meal-photos/*', (route) => route.fulfill({ path: `public${new URL(route.request().url()).pathname}` }))
    return Object.assign(page, { errors, press: (name: string | RegExp) => page.getByRole('button', { name, exact: true }).last().click() })
  }
  type Opened = Awaited<ReturnType<typeof open>>
  const until = async (done: () => unknown) => {
    for (let tries = 0; tries < 150 && !await done(); tries++) await new Promise((resolve) => setTimeout(resolve, 100))
    assert.ok(await done())
  }
  const boxesOf = (saved: MealPlan[]) => saved.at(-1)?.batches?.[0]?.boxes ?? []
  const goTo = (page: Page, hash: string) => page.evaluate((to) => { location.hash = to }, hash)
  /** From the week to a pot of six dinners for today. */
  const choose = async (page: Opened, language: IntroLanguage = 'en') => {
    const own = PREP_WORDS[language]
    await page.getByRole('link', { name: own.way }).click()
    await page.getByRole('slider', { name: own.many.dinner }).waitFor()
    await page.press(own.otherDay)
    await page.getByRole('dialog').getByRole('button', { name: dayName(TODAY, TODAY, language, FLOW_WORDS[language]), exact: true }).click()
    await page.getByRole('button', { name: own.cook.today, exact: true }).waitFor()
  }

  /** Every button big enough for a thumb, every word big enough for the eyes and none cut off, in three window sizes. */
  const look = async (page: Page, name: string, room: string) => {
    for (const [width, height] of [[320, 568], [375, 812], [1280, 800]]) {
      await page.setViewportSize({ width, height })
      const found = await page.evaluate((within) => {
        const all = (what: string) => [...document.querySelectorAll<HTMLElement>(within.split(', ').map((each) => `${each} ${what}`).join(', '))].filter((each) => each.checkVisibility()), short = (each: HTMLElement) => each.outerHTML.slice(0, 120)
        const words = all(':is(button, a, p, h1, h2, span, b, small, label, time)').filter((each) => [...each.childNodes].some((node) => node.nodeType === 3 && node.textContent!.trim()) && !each.closest('[aria-hidden=true]'))
        return {
          wide: document.documentElement.scrollWidth > innerWidth,
          // A reason is a line of text whose area to tap reaches 13 points further up and down.
          small: all(':is(button, a, input, select)').filter((each) => !each.closest('[aria-hidden=true], .reason')).filter((each) => { const { width, height } = (each.closest('label') ?? each).getBoundingClientRect(); return width < (each.closest('.box-marks') ? 42 : 44) || height < 43.99 }).map(short),
          tiny: words.filter((each) => parseFloat(getComputedStyle(each).fontSize) < 13).map(short),
          cut: words.filter((each) => getComputedStyle(each).display !== 'inline' && getComputedStyle(each).webkitLineClamp === 'none' && !each.matches('.sr-only') && each.scrollWidth > each.clientWidth + 1).map(short),
          nameless: all(':is(button, a)').filter((each) => !each.getAttribute('aria-label')?.trim() && !each.textContent!.trim()).map(short),
        }
      }, room)
      assert.deepEqual(found, { wide: false, small: [], tiny: [], cut: [], nameless: [] }, `${name} at ${width}`)
    }
  }

  it('someone cooks once, and the page remembers which box goes where and how many are left', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend)
    await choose(page)
    const slider = page.getByRole('slider', { name: words.many.dinner }), says = (count: number) => page.waitForFunction((text) => document.querySelector('.box-slider input')!.getAttribute('aria-valuetext') === text, words.meals.dinner(count))
    await says(6)
    await slider.focus()
    await page.keyboard.press('ArrowLeft')
    await says(5)
    await page.keyboard.press('ArrowRight')
    await says(6)
    const dish = await page.locator('h1').innerText(), places = await page.locator('.prep-places').innerText()

    await page.press(words.cook.today)
    await page.getByRole('button', { name: words.isCooked, exact: true }).waitFor()
    assert.equal(await page.locator('h1').innerText(), dish)
    await until(() => boxesOf(saved).length === 6)
    assert.ok(boxesOf(saved).every(({ place }) => place === 'pot'), 'it waits until it is cooked')

    await page.press(words.isCooked)
    await page.getByRole('heading', { level: 1, name: words.fill }).waitFor()
    await until(() => boxesOf(saved).every(({ place }) => place !== 'pot'))
    const [fridge, freezer] = (['fridge', 'freezer'] as const).map((place) => boxesOf(saved).filter((box) => box.place === place).length)
    assert.equal(words.places(fridge, freezer), places, 'as it was promised before cooking')
    for (const [place, count] of [['fridge', fridge], ['freezer', freezer]] as const) assert.equal(await page.locator(`.box-place[data-place=${place}] li`).count(), count, place)
    await page.getByRole('spinbutton').fill('3000')
    await page.getByRole('heading', { level: 1, name: /^Your pot holds 3.000\sg$/ }).waitFor()
    assert.match(await page.locator('.prep-numbers b').innerText(), /^500\sg$/)
    await page.getByRole('timer').waitFor()

    // The steam is still out, and the first dinner is eaten.
    await goTo(page, '/')
    const card = page.getByRole('region', { name: words.yours.dinner }), left = (count: number) => card.locator('.box-count b').getByText(String(count), { exact: true }).waitFor()
    await left(6)
    await card.getByText(words.enough(weekday(addDays(TODAY, 5), 'en'))).waitFor()
    const meals = () => backend.writes.filter(({ table }) => table === 'log_structured_meal').length, eaten = () => boxesOf(saved).filter(({ gone }) => gone?.how === 'eaten').length
    await card.getByRole('button', { name: words.ateOne, exact: true }).click()
    await left(5)
    await until(() => meals() === 1 && eaten() === 1)
    await card.getByRole('button', { name: flow.undo, exact: true }).click()
    await left(6)
    await until(() => eaten() === 0)
    await card.getByRole('button', { name: words.ateOne, exact: true }).click()
    await left(5)
    await until(() => eaten() === 1)

    await page.reload()
    await left(5)
    await card.getByRole('button', { name: `${dayName(TODAY, TODAY, 'en', flow)}, ${words.place.eaten}`, exact: true }).waitFor()
    assert.equal(await card.locator('.box-marks li').count(), 6)

    // Whatever page is open, it calls when the boxes have to go into the cold.
    const call = page.getByRole('alert').filter({ hasText: words.cold })
    assert.equal(await call.count(), 0)
    await stopTime(page)
    await page.clock.fastForward((cooling(saved.at(-1)!.batches![0], whole) + 1) * 60_000)
    await call.getByRole('button', { name: words.away(5), exact: true }).click()
    await call.waitFor({ state: 'detached' })
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('the week and the meal of today say that the box is ready', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend)
    await choose(page)
    const dish = await page.locator('h1').innerText()
    await page.press(words.cook.today)
    await page.press(words.isCooked)
    await until(() => boxesOf(saved).some(({ place }) => place === 'fridge'))
    await goTo(page, '/meal-plan')
    const dinner = page.getByRole('button', { name: dish }).first()
    assert.match(await dinner.innerText(), new RegExp(words.from.fridge.replaceAll(' ', '\\s')))
    await dinner.click()
    await page.getByText(words.heat).first().waitFor()
    assert.equal(await page.getByRole('link', { name: read('names/en').cook.now, exact: true }).count(), 0, 'nobody cooks a box again')
    await page.getByRole('button', { name: flow.log, exact: true }).click()
    await until(() => boxesOf(saved).filter(({ gone }) => gone).length === 1)
    assert.ok(Object.values(saved.at(-1)!.days).every((meals) => Object.values(meals).every((planned) => !planned.box)), 'no box is saved with the days')
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a box counts for the meal it was eaten as, on whatever page that meal is changed', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend), eaten = () => boxesOf(saved).filter(({ gone }) => gone?.how === 'eaten').length
    await choose(page)
    const dish = await page.locator('h1').innerText()
    await page.press(words.cook.today)
    await page.press(words.isCooked)
    await until(() => boxesOf(saved).some(({ place }) => place === 'fridge'))
    await goTo(page, '/')
    await page.getByRole('region', { name: words.yours.dinner }).getByRole('button', { name: words.ateOne, exact: true }).click()
    await until(() => eaten() === 1)

    // Swiping is for a finger. The button behind the meal does the rest.
    await goTo(page, '/nutrition')
    await page.locator('[data-dayline-card]').filter({ hasText: dish }).first().locator('button[aria-label=Delete]').dispatchEvent('click')
    await until(() => eaten() === 0)

    // The box in the editor, without its last food.
    await page.getByRole('button').filter({ hasText: /^Dinner\d/ }).first().click()
    const meal = page.getByRole('dialog').last(), foods = meal.getByRole('button', { name: '×', exact: true })
    await meal.getByRole('button').filter({ hasText: words.from.fridge }).first().click()
    await foods.last().click()
    await meal.getByRole('button', { name: /^Save meal/ }).click()
    await until(() => eaten() === 1)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('both pages of a pot warn who should not eat it, and a pot that is not there leads to the week', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend, { hash: '/meal-plan/prep?dish=CN134&meal=dinner' }), names = read('names/en')
    await page.getByRole('heading', { level: 1, name: names.dishes.CN134 }).waitFor()
    await page.getByText(names.cautions.choking).waitFor()
    await page.locator('.flow-ends').getByRole('button', { name: /^Cook/ }).click()
    await page.getByRole('button', { name: words.isCooked, exact: true }).waitFor()
    await page.getByText(names.cautions.choking).waitFor()

    // The way to the explanation has its own line below the title.
    await page.setViewportSize({ width: 320, height: 568 })
    await page.getByRole('link', { name: names.cook.now, exact: true }).click()
    const help = page.locator('.cook .page-top .quiet-link'), title = page.locator('.cook .page-top h1')
    await help.waitFor()
    const [below, above] = [await help.boundingBox(), await title.boundingBox()]
    assert.ok(below!.y >= above!.y + above!.height && below!.x < 40 && below!.x + below!.width <= 320, JSON.stringify({ below, above }))

    await goTo(page, '/meal-plan/prep?batch=gone')
    await page.waitForFunction(() => location.hash === '#/meal-plan')
    await page.getByRole('button', { name: flow.plan, exact: true }).click()
    await page.press(flow.settings.end)
    await page.getByText(`${flow.settings.endText} ${words.endPlan}`).waitFor()
    assert.equal(boxesOf(saved).length, 6)
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a box no meal is left for says until when it is good, and not a day it would be eaten on', async () => {
    const first = planBackend(plannedWeek()), page = await open(first.backend, { hash: '/meal-plan/prep?dish=FR144&meal=dinner' })
    await page.locator('.flow-ends').getByRole('button', { name: /^Cook/ }).click()
    await page.getByRole('button', { name: words.isCooked, exact: true }).click()
    await page.locator('.boxes li').first().waitFor()
    assert.deepEqual(await page.locator('.boxes li b').allTextContents(), ['Today', 'Tomorrow', 'Wednesday'])
    await until(() => boxesOf(first.saved).length === 3)
    await page.context().close()

    const plan = first.saved.at(-1)!
    // Eaten out of the library, the box is gone from the fridge, and back in it when the meal is taken out.
    const { backend, saved } = planBackend(plan), week = await open(backend), sheet = week.getByRole('dialog'), plate = PLATE_WORDS.en, gone = () => boxesOf(saved).filter((box) => box.gone).length
    await week.press(new RegExp(`^${plate.allDishes}`))
    for (const name of ['French', FLOW_WORDS.en.meal.dinner]) await sheet.getByRole('button', { name, exact: true }).click()
    await sheet.locator('[aria-current=true]').click()
    await sheet.last().getByRole('button', { name: /^Add all/ }).waitFor()
    assert.equal(await sheet.last().getByRole('button', { name: new RegExp(`^(${plate.tonight}|${plate.takeIt})$`) }).count(), 0, 'a box is no dish to cook')
    await sheet.last().getByRole('button', { name: /^Add all/ }).click()
    await until(() => gone() === 1)
    await sheet.last().getByRole('button', { name: plate.takeOut.dinner }).click()
    await until(() => gone() === 0)
    assert.deepEqual(week.errors, [])
    await week.context().close()

    const days = Object.fromEntries(Object.entries(plan.days).map(([day, meals]) => [day, day > TODAY && meals.dinner ? { ...meals, dinner: { ...meals.dinner, mine: true as const } } : meals]))
    const again = await open(planBackend({ ...plan, days }).backend, { hash: `/meal-plan/prep?batch=${plan.batches![0].id}` })
    await again.locator('.boxes li').first().waitFor()
    assert.deepEqual(await again.locator('.boxes li b').allTextContents(), ['Today', 'eat by Wednesday', 'eat by Wednesday'])
    await again.getByText(words.leftOver(2, 'Wednesday'), { exact: true }).waitFor()
    assert.deepEqual([...page.errors, ...again.errors], [])
    await again.context().close()
  })

  it('the simple plate stays the same in three kitchens, and only its seasoning changes', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend, { hash: `/meal-plan/plate?day=${TODAY}&meal=dinner` }), simple = SIMPLE_WORDS.en
    await page.getByRole('button', { name: simple.plate, exact: true }).click()
    const { styles } = whole.simple.words.en, titles = new Set<string>()
    for (const [id, name, region] of [['thai', 'Thai', 'Asian'], ['italian', 'Italian', 'European'], ['mexican', 'Mexican', 'Latin American']]) {
      await page.getByRole('button', { name: region, exact: true }).click()
      await page.getByRole('button', { name, exact: true }).click()
      await page.locator('.seasoned').getByText(styles[id]).waitFor()
      titles.add(await page.locator('h1').innerText())
    }
    assert.equal(titles.size, 1, [...titles].join(' | '))
    await page.getByRole('button', { name: simple.tonight, exact: true }).click()
    await until(() => /^simple:.*:mexican:\d$/.test(saved.at(-1)?.days[TODAY].dinner?.dish ?? ''))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('the smallest phone shows six boxes in a row, whole names of days, and every plate in its place', async () => {
    const { backend, saved } = planBackend(plannedWeek()), page = await open(backend)
    await choose(page)
    await page.press(words.cook.today)
    await page.press(words.isCooked)
    await until(() => boxesOf(saved).some(({ place }) => place === 'freezer'))
    await page.setViewportSize({ width: 320, height: 568 })
    const frozen = await page.locator('[data-place=freezer] .boxes li').evaluateAll((all) => all.map((each) => {
      const box = each.querySelector('.box')!.getBoundingClientRect(), name = each.querySelector('b')!
      return { left: box.left, right: box.right, lines: Math.round(name.getBoundingClientRect().height / parseFloat(getComputedStyle(name).lineHeight)) }
    }))
    assert.equal(frozen.length, 3)
    assert.ok(frozen.every(({ left, lines }, at) => lines === 1 && (!at || left > frozen[at - 1].right)), JSON.stringify(frozen))
    await goTo(page, '/')
    await page.locator('.box-marks li').first().waitFor()
    const rows = await page.locator('.box-marks li').evaluateAll((all) => all.map((each) => each.getBoundingClientRect().top))
    assert.equal(rows.length, 6)
    assert.equal(new Set(rows).size, 1, rows.join(', '))

    await goTo(page, `/meal-plan/plate?day=${addDays(TODAY, 6)}&meal=dinner`)
    await page.getByRole('button', { name: SIMPLE_WORDS.en.plate, exact: true }).click()
    await page.getByRole('button', { name: /^Change / }).last().click()
    await page.locator('.simple-row').first().waitFor()
    assert.deepEqual(await page.locator('.simple-row button').evaluateAll((all) => all.filter((each) => {
      const own = each.getBoundingClientRect(), plate = each.querySelector('.small-plate')!.getBoundingClientRect()
      return each.scrollWidth > each.clientWidth + 1 || plate.left < own.left || plate.right > own.right
    }).map(({ textContent }) => textContent)), [])
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  it('a kitchen without a simple plate leads back to its dishes, and Thai titles have room for their marks', async () => {
    const plan = plannedWeek({ kitchens: ['thai'], stop: 1, diet: 'vegan', leaveOut: ['soy', 'sesame', 'gluten'] }), { backend } = planBackend(plan), simple = SIMPLE_WORDS.th
    const { kitchen } = book.dishes.find(({ id }) => id === plan.days[TODAY].dinner!.dish)! // the plate stands in the kitchen of its dish
    const page = await open(backend, { hash: `/meal-plan/plate?day=${TODAY}&meal=dinner`, language: 'th' })
    await page.getByRole('button', { name: simple.plate, exact: true }).click()
    await page.getByText(simple.none).waitFor()
    assert.equal(await page.locator('.plate, .dish-ends button:disabled').count(), 0, 'no empty place and nothing that cannot be pressed')
    await page.locator('.dish-ends').getByRole('button', { name: simple.dishes(read('names/th').kitchens[kitchen]), exact: true }).click()
    await page.locator('.plate').waitFor()
    assert.ok(await page.locator('h1').evaluate((title) => { const { lineHeight, fontSize } = getComputedStyle(title); return parseFloat(lineHeight) / parseFloat(fontSize) >= 1.3 }))
    assert.deepEqual(page.errors, [])
    await page.context().close()
  })

  for (const language of ['en', 'ro', 'th'] as const) {
    it(`fits a phone and a desk, for eyes and fingers (${language})`, async () => {
      const { backend, saved } = planBackend(plannedWeek()), page = await open(backend, { language }), own = PREP_WORDS[language]
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await choose(page, language)
      await look(page, 'choose', '.prep')
      await page.press(own.cook.today)
      await page.getByRole('button', { name: own.isCooked, exact: true }).waitFor()
      await look(page, 'the pot', '.prep')
      await page.press(own.isCooked)
      await page.getByRole('heading', { level: 1, name: own.fill }).waitFor()
      await look(page, 'the boxes', '.prep')
      await until(() => boxesOf(saved).every(({ place }) => place !== 'pot'))
      await goTo(page, '/')
      await page.getByRole('region', { name: own.yours.dinner }).waitFor()
      await look(page, 'the card', '.box-cards')
      assert.deepEqual(page.errors, [])
      await page.context().close()
    })

    it(`asks what to cook and shows every dish on a phone and a desk (${language})`, async () => {
      const own = FLOW_WORDS[language], plate = PLATE_WORDS[language], plan = plannedWeek(), page = await open(planBackend({ ...plan, days: {}, answers: { ...plan.answers, week: false } }).backend, { language })
      await page.emulateMedia({ reducedMotion: 'reduce' })
      await page.getByRole('heading', { level: 1, name: own.meals }).waitFor()
      await page.getByRole('radio', { name: new RegExp(`^${own.ask.one}`) }).check()
      await look(page, 'what to cook', '.week')
      await page.getByRole('button', { name: own.meal.dinner, exact: true }).click()
      await page.getByRole('button', { name: own.ask.show, exact: true }).click()
      await page.locator('.dish-row-photos label').nth(1).click()
      await page.locator('.plate-says').waitFor()
      await look(page, 'one meal', '.dish, .dish-row, .kitchens')
      await page.locator('.dish-row').getByRole('button', { name: plate.allDishes }).click()
      await page.locator('.library > li').nth(20).waitFor()
      await look(page, 'the library', '.plan-sheet')
      assert.deepEqual(page.errors, [])
      await page.context().close()
    })
  }
})
