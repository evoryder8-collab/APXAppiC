import assert from 'node:assert/strict'
import { test } from 'node:test'
import { clockText, effortTime, plannedTime, steppedTime, typedTime } from '../src/lib/effortTime.ts'

// The same numbers as LastTimeTests.swift: both apps read the same rows.
test('a time reads as a person says it', () => {
  assert.deepEqual([45, 60, 90, 1_800, 5_405, 0].map(effortTime), ['45 s', '1 min', '1:30 min', '30 min', '90:05 min', '0 s'])
  assert.deepEqual([0, 5, 59.2, 60, 119.4].map(clockText), ['0:00', '0:05', '1:00', '1:00', '2:00'])
})

test('a target planned in seconds is said in minutes only where a person would', () => {
  const plan = (rep_min: number, rep_max: number, rep_unit = 'seconds') => plannedTime({ rep_min, rep_max, rep_unit })
  assert.equal(plan(180, 180), '3 min')
  assert.equal(plan(90, 90), '1:30 min')
  assert.equal(plan(120, 180), '2-3 min')
  assert.equal(plan(60, 90), null, '60 to 90 seconds already reads right')
  assert.equal(plan(30, 45), null)
  assert.equal(plan(8, 12, 'reps'), null)
})

test('minutes and seconds are typed without arithmetic', () => {
  assert.equal(typedTime('30', ''), 1_800)
  assert.equal(typedTime('', '45'), 45)
  assert.equal(typedTime('1', '30'), 90)
  assert.equal(typedTime('', '90'), 90)
  assert.equal(typedTime('', ''), null)
})

test('plus and minus move a hold by seconds and a walk by minutes', () => {
  assert.deepEqual([45, 47, 120, 600, 1_500, null].map(value => steppedTime(value, true)), [50, 50, 150, 900, 1_800, 30])
  assert.equal(steppedTime(null, true, true), 600)
  assert.deepEqual([50, 120, 150, 600, 1_800, 5].map(value => steppedTime(value, false)), [45, 115, 120, 570, 1_500, 5])
})
