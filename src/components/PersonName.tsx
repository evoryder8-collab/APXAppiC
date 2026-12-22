/** What the app calls an account until its owner types a name. */
export const isDefaultName = (name: string): boolean => name.startsWith('APEX ')

/** The name for a label or a picture, where PersonName cannot stand. */
export const nameText = (name: string | undefined, t: (value: string) => string): string => (
  name && !isDefaultName(name) ? name : t('FITR MAX athlete')
)

/** A name that a person typed is not interface text, so "May" stays May in Romanian. Only the default names of the app are. */
export function PersonName({ name }: { name: string }) {
  return <span data-no-translate={isDefaultName(name) ? undefined : ''} className="[overflow-wrap:anywhere]">{name}</span>
}
