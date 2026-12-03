let filterRows = [];

self.onmessage = (event) => {
  const message = event.data;
  if (message.type === "init") {
    filterRows = message.rows || [];
    self.postMessage({ type: "ready", count: filterRows.length });
    return;
  }

  if (message.type !== "filter") {
    return;
  }

  const { maxMagnitude, maxDistance, labelFilter, reliableDistanceOnly } = message;
  const indices = [];
  for (const row of filterRows) {
    const magnitude = row.apparent_magnitude ?? Infinity;
    if (magnitude > maxMagnitude || row.distance_ly > maxDistance) {
      continue;
    }
    if (reliableDistanceOnly && !row.distance_reliable) {
      continue;
    }
    if (labelFilter === "labelable" && !row.has_label) {
      continue;
    }
    if (labelFilter === "trivial" && !row.has_common_name) {
      continue;
    }
    indices.push(row.index);
  }
  self.postMessage({ type: "filterResult", requestId: message.requestId, indices });
};
