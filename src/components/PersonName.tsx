/** What the app calls an account until its owner types a name. */
export const isDefaultName = (name: string): boolean => name.startsWith('APEX ')

/** A name that a person typed is not interface text, so "May" stays May in Romanian. Only the default names of the app are. */
export function PersonName({ name }: { name: string }) {
  return <span data-no-translate={isDefaultName(name) ? undefined : ''} className="[overflow-wrap:anywhere]">{name}</span>
}
