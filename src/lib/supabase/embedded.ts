/**
 * An embedded relation arrives as a list, or as a single object (or null) when
 * its foreign key is unique, as staff.profile_id is.
 */
export function firstEmbedded<T>(value: T | T[] | null | undefined): T | null {
  if (Array.isArray(value)) return value[0] ?? null;
  return value ?? null;
}
