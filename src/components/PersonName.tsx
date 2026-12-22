/** A name that a person typed is not interface text, so "May" stays May in Romanian. Only the default names of the app are. */
export function PersonName({ name }: { name: string }) {
  return <span data-no-translate={name.startsWith('APEX ') ? undefined : ''} className="[overflow-wrap:anywhere]">{name}</span>
}
