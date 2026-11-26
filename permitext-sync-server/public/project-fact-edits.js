export function changedProjectFactKeys(before, after) {
  const previous = new Map(before.map(fact => [fact.key, JSON.stringify(fact)]));
  const next = new Map(after.map(fact => [fact.key, JSON.stringify(fact)]));
  return [...new Set([...previous.keys(), ...next.keys()])].filter(key => previous.get(key) !== next.get(key));
}

export function mergeProjectFactEdits(current, submitted, keys) {
  const changed = new Set(keys);
  return [
    ...current.filter(fact => !changed.has(fact.key)),
    ...submitted.filter(fact => changed.has(fact.key))
  ];
}

export function materializeProjectFactEdit(current, submitted) {
  const { structuredFactKeys, ...project } = submitted;
  if (!structuredFactKeys || project.deletedAt) return { project };
  if (!current || current.deletedAt) {
    return { rejection: { code: "PROJECT_UNAVAILABLE", message: "This Project is no longer available for editing." } };
  }
  const structuredFacts = mergeProjectFactEdits(current.structuredFacts || [], project.structuredFacts, structuredFactKeys);
  if (structuredFacts.length > 100) {
    return { rejection: { code: "PROJECT_FACT_LIMIT", message: "Projects can have up to 100 structured facts." } };
  }
  return { project: { ...project, structuredFacts } };
}
