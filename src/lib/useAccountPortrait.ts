import { useEffect, useState } from 'react'
import { personaBySlug } from './persona'
import { bespokeProtocolFor } from './profilePolicy'
import { supabase } from './supabase'
import type { Profile } from './types'

export function useAccountPortrait(profile: Profile | null | undefined): string | undefined {
  const path = profile?.avatar_path
  const ownedPath = path && profile && path.startsWith(profile.user_id.toLowerCase() + '/') ? path : null
  const revision = profile?.updated_at
  const [signed, setSigned] = useState<{ path: string; revision?: string; url: string }>()

  useEffect(() => {
    let current = true
    if (ownedPath && supabase) {
      void supabase.storage.from('apex-progress').createSignedUrl(ownedPath, 3600).then(({ data }) => {
        if (current && data?.signedUrl) setSigned({ path: ownedPath, revision, url: data.signedUrl })
      }).catch(() => {})
    }
    return () => { current = false }
  }, [ownedPath, revision])

  if (ownedPath && signed?.path === ownedPath && signed.revision === revision) return signed.url
  return profile && bespokeProtocolFor(profile) ? personaBySlug(profile.persona).portrait : undefined
}
