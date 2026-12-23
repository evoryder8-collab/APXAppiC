/** What the app, and the server in a coach's list, call an account until its owner types a name. */
export const isDefaultName = (name: string): boolean => ['APEX Athlete', 'APEX client', 'APEX coach'].includes(name)

/** The name for a label or a picture, where PersonName cannot stand. */
export const nameText = (name: string | undefined, t: (value: string) => string): string => (
  name && !isDefaultName(name) ? name : t('FITR MAX athlete')
)

/** A name that a person typed is not interface text, so "May" stays May in Romanian. Only the default names of the app are. */
export function PersonName({ name }: { name: string }) {
  return <span data-no-translate={isDefaultName(name) ? undefined : ''} className="[overflow-wrap:anywhere]">{isDefaultName(name) ? 'FITR MAX athlete' : name}</span>
}

/** Who provides a coach plan: the coach, or the app when the coach has no name yet. */
export function CoachName({ name }: { name: string | undefined }) {
  return <span data-no-translate>{nameText(name, () => 'FITR MAX')}</span>
}
