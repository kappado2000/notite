// La ce conturi ținem minte o parolă abia generată pe o pagină.
// Listă goală = facem un cont NOU cu ea.

/// [existing] = contul găsit pentru utilizator (dacă există), [logins] =
/// conturile site-ului, [signup] = pagina e de creare a unui cont nou.
export function generatedTargets({ existing, logins, username, signup }) {
  if (existing) return [existing];
  // adresă nouă sau înregistrare: nu o lipim de conturile vechi ale site-ului
  if ((username || '').trim() || signup) return [];
  // formular de schimbare fără email: la toate, o confirmi la cel corect
  return logins;
}
