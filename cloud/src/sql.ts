/** The only thing the code asks of a database: run a statement, get rows. Tests run it on an in-process Postgres (PGlite), production on Supabase. */
export interface Sql {
  query<T = Record<string, unknown>>(text: string, params?: unknown[]): Promise<T[]>;
}
