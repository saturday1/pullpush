import { useSyncExternalStore } from 'react'
import { KG_TO_LBS } from '../constants/units'
import { STORAGE } from '../constants/storage'

export type WeightUnit = 'both' | 'kg' | 'lbs'

function getStored(): WeightUnit {
  const v = localStorage.getItem(STORAGE.WEIGHT_UNIT)
  if (v === 'kg' || v === 'lbs' || v === 'both') return v
  return 'both'
}

// Shared across all components so a change in Settings updates every screen at once
let current: WeightUnit = getStored()
const listeners = new Set<() => void>()

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => { listeners.delete(listener) }
}

function setWeightUnit(u: WeightUnit): void {
  current = u
  localStorage.setItem(STORAGE.WEIGHT_UNIT, u)
  listeners.forEach(l => l())
}

export function useWeightUnit(): [WeightUnit, (unit: WeightUnit) => void] {
  const unit = useSyncExternalStore(subscribe, () => current)
  return [unit, setWeightUnit]
}

export function toLbs(kg: number): number {
  return +(kg * KG_TO_LBS).toFixed(1)
}

export function formatWeight(kg: number, unit: WeightUnit): string {
  const lbs = toLbs(kg)
  switch (unit) {
    case 'kg': return `${kg} kg`
    case 'lbs': return `${lbs} lbs`
    case 'both': return `${kg} kg / ${lbs} lbs`
  }
}

export function formatWeightJsx(kg: number, unit: WeightUnit): [string, string | null] {
  const lbs = toLbs(kg)
  switch (unit) {
    case 'kg': return [`${kg} kg`, null]
    case 'lbs': return [`${lbs} lbs`, null]
    case 'both': return [`${kg} kg`, `${lbs} lbs`]
  }
}
