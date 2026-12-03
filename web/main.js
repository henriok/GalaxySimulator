import * as THREE from "three";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";

const sceneHost = document.querySelector("#scene");
const summary = document.querySelector("#summary");
const hoverCard = document.querySelector("#hoverCard");
const labelLayer = document.querySelector("#labelLayer");
const magRange = document.querySelector("#magRange");
const distanceRange = document.querySelector("#distanceRange");
const magValue = document.querySelector("#magValue");
const distanceValue = document.querySelector("#distanceValue");
const visibleCount = document.querySelector("#visibleCount");
const modeHint = document.querySelector("#modeHint");
const dataStats = document.querySelector("#dataStats");
const earthVisibilityButton = document.querySelector("#earthVisibility");
const nameLabelsButton = document.querySelector("#nameLabels");
const labelFilterButton = document.querySelector("#labelFilter");
const distanceQualityButton = document.querySelector("#distanceQuality");
const searchInput = document.querySelector("#searchInput");
const searchButton = document.querySelector("#searchButton");
const searchSuggestions = document.querySelector("#searchSuggestions");

let stars = [];
let visibleStars = [];
let labelsEnabled = false;
let labelFilter = "all";
let trivialOnlyLabels = false;
let reliableDistanceOnly = true;
let earthVisibilityEnabled = false;
let points = null;
let filterWorker = null;
let filterRequestId = 0;
let latestSearchStarId = null;

const raycaster = new THREE.Raycaster();
const pointer = new THREE.Vector2();
const color = new THREE.Color();
raycaster.params.Points.threshold = 2.5;

const scene = new THREE.Scene();
scene.background = new THREE.Color("#03050b");

const camera = new THREE.PerspectiveCamera(60, window.innerWidth / window.innerHeight, 0.05, 200000);
camera.position.set(16, 14, 24);

const renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: "high-performance" });
renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
renderer.setSize(window.innerWidth, window.innerHeight);
sceneHost.appendChild(renderer.domElement);

const controls = new OrbitControls(camera, renderer.domElement);
controls.enableDamping = true;
controls.dampingFactor = 0.05;
controls.minDistance = 0.1;
controls.maxDistance = 100000;

scene.add(new THREE.AmbientLight("#ffffff", 1));

const grid = new THREE.GridHelper(40, 8, "#20305a", "#111a34");
grid.material.opacity = 0.28;
grid.material.transparent = true;
scene.add(grid);

function formatNumber(value, digits = 2) {
  if (value === null || value === undefined || Number.isNaN(value)) {
    return "okant";
  }
  return value.toLocaleString("sv-SE", { maximumFractionDigits: digits });
}

function sourceSuffix(source) {
  if (!source) {
    return "";
  }
  if (source.startsWith("estimated")) {
    return " (uppskattad)";
  }
  return ` (${source})`;
}

function displayName(star) {
  if (star.common_name && star.constellation_name && star.common_name !== star.constellation_name) {
    return `${star.common_name} / ${star.constellation_name}`;
  }
  return star.common_name || star.constellation_name || star.catalog_name;
}

function labelName(star) {
  if (trivialOnlyLabels) {
    return star.common_name || null;
  }
  if (star.common_name && star.constellation_name && star.common_name !== star.constellation_name) {
    return `${star.common_name} / ${star.constellation_name}`;
  }
  return star.common_name || star.constellation_name || null;
}

function searchableText(star) {
  return [
    displayName(star),
    labelName(star),
    star.common_name,
    star.constellation_name,
    star.catalog_name,
    star.source_id ? `Gaia DR3 ${star.source_id}` : null,
    ...(star.aliases || []),
  ]
    .filter(Boolean)
    .join(" ")
    .toLowerCase();
}

function brightnessForMagnitude(magnitude) {
  if (magnitude === null) {
    return 0.3;
  }
  return THREE.MathUtils.clamp((8 - magnitude) / 12, 0.08, 1);
}

function setColorForStar(target, offset, star) {
  color.set(star.color_hex);
  const brightness = earthVisibilityEnabled ? brightnessForMagnitude(star.apparent_magnitude) : 1;
  color.multiplyScalar(brightness);
  target[offset] = color.r;
  target[offset + 1] = color.g;
  target[offset + 2] = color.b;
}

function updateRanges() {
  const finiteMagnitudes = stars
    .filter((star) => star.id !== "sun")
    .map((star) => star.apparent_magnitude)
    .filter((value) => value !== null && Number.isFinite(value));
  const maxMagnitude = Math.ceil(Math.max(...finiteMagnitudes, 20));
  const minMagnitude = finiteMagnitudes.length ? Math.floor(Math.min(...finiteMagnitudes)) : -2;
  magRange.min = String(minMagnitude);
  magRange.max = String(maxMagnitude);
  magRange.value = String(maxMagnitude);

  const distanceCandidates = (reliableDistanceOnly ? stars.filter((star) => star.distance_reliable) : stars)
    .map((star) => star.distance_ly)
    .filter((value) => value !== null && Number.isFinite(value));
  const maxDistance = Math.ceil(Math.max(...distanceCandidates, 100));
  distanceRange.max = String(maxDistance);
  distanceRange.value = String(maxDistance);
}

function applyFilteredIndices(indices) {
  visibleStars = indices.map((index) => stars[index]).filter(Boolean);
  rebuildGeometryFromVisible();
}

function rebuildGeometry() {
  const maxMagnitude = Number(magRange.value);
  const maxDistance = Number(distanceRange.value);
  if (filterWorker) {
    const requestId = ++filterRequestId;
    filterWorker.postMessage({ type: "filter", requestId, maxMagnitude, maxDistance, labelFilter, reliableDistanceOnly });
    return;
  }
  const indices = [];
  stars.forEach((star, index) => {
    const magnitude = star.apparent_magnitude ?? Infinity;
    const passesLabelFilter =
      labelFilter === "all" ||
      (labelFilter === "labelable" && labelName(star)) ||
      (labelFilter === "trivial" && star.common_name);
    const passesDistanceQuality = !reliableDistanceOnly || star.distance_reliable;
    if (magnitude <= maxMagnitude && star.distance_ly <= maxDistance && passesLabelFilter && passesDistanceQuality) {
      indices.push(index);
    }
  });
  applyFilteredIndices(indices);
}

function rebuildGeometryFromVisible() {
  const positions = new Float32Array(visibleStars.length * 3);
  const colors = new Float32Array(visibleStars.length * 3);
  visibleStars.forEach((star, index) => {
    const offset = index * 3;
    positions[offset] = star.x_ly;
    positions[offset + 1] = star.z_ly;
    positions[offset + 2] = -star.y_ly;
    setColorForStar(colors, offset, star);
  });

  const geometry = new THREE.BufferGeometry();
  geometry.setAttribute("position", new THREE.BufferAttribute(positions, 3));
  geometry.setAttribute("color", new THREE.BufferAttribute(colors, 3));
  geometry.computeBoundingSphere();

  const material = new THREE.PointsMaterial({
    size: earthVisibilityEnabled ? 0.22 : 0.16,
    sizeAttenuation: true,
    vertexColors: true,
    transparent: true,
    opacity: earthVisibilityEnabled ? 0.95 : 0.86,
    depthWrite: false,
  });

  if (points) {
    scene.remove(points);
    points.geometry.dispose();
    points.material.dispose();
  }
  points = new THREE.Points(geometry, material);
  scene.add(points);
  updateStats();
  renderLabels();
}

function updateStats() {
  const maxMagnitude = Number(magRange.value);
  const maxDistance = Number(distanceRange.value);
  const namedVisible = visibleStars.filter((star) => star.common_name).length;
  const labelableVisible = visibleStars.filter((star) => labelName(star)).length;
  const reliableVisible = visibleStars.filter((star) => star.distance_reliable).length;
  const sourceCounts = visibleStars.reduce((counts, star) => {
    counts[star.source_type] = (counts[star.source_type] || 0) + 1;
    return counts;
  }, {});
  visibleCount.textContent = `${visibleStars.length.toLocaleString("sv-SE")} synliga`;
  magValue.textContent = formatNumber(maxMagnitude, 1);
  distanceValue.textContent = `${formatNumber(maxDistance, 0)} ly`;
  modeHint.textContent = earthVisibilityEnabled ? "Färg/ljus vägs med magnitud från jorden" : "Färg = spektralklass";
  dataStats.textContent = `${namedVisible} trivialnamn, ${labelableVisible} etiketter, ${reliableVisible} med pålitligt avstånd. Gaia ${sourceCounts.gaia_dr3 || 0}, SIMBAD ${sourceCounts.simbad_supplement || 0}, referens ${sourceCounts.solar_reference || 0}.`;
}

function showHover(star, clientX, clientY) {
  const title = displayName(star);
  hoverCard.innerHTML = `
    <strong>${title}</strong>
    <div>Trivialnamn: ${star.common_name ?? "inget"}</div>
    <div>Stjärnbildsnamn: ${star.constellation_name ?? "inget"}${sourceSuffix(star.constellation_name_source)}</div>
    <div>Katalognamn: ${star.catalog_name}</div>
    <div>Alias: ${star.aliases?.length ? star.aliases.slice(0, 5).join(", ") : "inga"}</div>
    <div>Källa: ${star.source_type ?? "okänd"}</div>
    <div>Spektralklass: ${star.spectral_class ?? "okänd"}${sourceSuffix(star.spectral_class_source)}</div>
    <div>Stjärnbild: ${star.constellation ?? "okänd"}${sourceSuffix(star.constellation_source)}</div>
    <div>Massa: ${formatNumber(star.mass_solar, 3)} Msol${sourceSuffix(star.mass_source)}</div>
    <div>Luminositet: ${formatNumber(star.luminosity_solar, 3)} Lsol${sourceSuffix(star.luminosity_source)}</div>
    <div>Magnitud från jorden: ${formatNumber(star.apparent_magnitude, 2)}</div>
    <div>Avstånd: ${formatNumber(star.distance_ly, 2)} ly</div>
    <div>Distanskälla: ${star.distance_source ?? "okänd"}</div>
    <div>Distanskvalitet: ${star.distance_quality ?? "okänd"}${star.parallax_over_error ? ` (parallax S/N ${formatNumber(star.parallax_over_error, 1)})` : ""}</div>
  `;
  hoverCard.style.left = `${Math.min(clientX + 16, window.innerWidth - 330)}px`;
  hoverCard.style.top = `${Math.min(clientY + 16, window.innerHeight - 220)}px`;
  hoverCard.style.display = "block";
}

function pickStar(event) {
  if (!points) {
    return;
  }
  pointer.x = (event.clientX / window.innerWidth) * 2 - 1;
  pointer.y = -(event.clientY / window.innerHeight) * 2 + 1;
  raycaster.setFromCamera(pointer, camera);
  const [hit] = raycaster.intersectObject(points);
  if (!hit || hit.index === undefined) {
    hoverCard.style.display = "none";
    return;
  }
  showHover(visibleStars[hit.index], event.clientX, event.clientY);
}

function renderLabels() {
  labelLayer.innerHTML = "";
  if (!labelsEnabled) {
    return;
  }
  for (const star of visibleStars) {
    const labelText = labelName(star);
    if (!labelText) {
      continue;
    }
    const vector = new THREE.Vector3(star.x_ly, star.z_ly, -star.y_ly).project(camera);
    if (vector.z < -1 || vector.z > 1) {
      continue;
    }
    const label = document.createElement("div");
    label.className = "star-label";
    if (star.id === latestSearchStarId) {
      label.classList.add("highlight");
    }
    label.textContent = labelText;
    label.style.left = `${((vector.x + 1) / 2) * window.innerWidth}px`;
    label.style.top = `${((-vector.y + 1) / 2) * window.innerHeight}px`;
    labelLayer.appendChild(label);
  }
}

function focusStar(star) {
  latestSearchStarId = star.id;
  const target = new THREE.Vector3(star.x_ly, star.z_ly, -star.y_ly);
  const direction = target.clone().normalize();
  if (direction.lengthSq() === 0) {
    direction.set(1, 0.4, 1).normalize();
  }
  const distance = Math.max(2.5, Math.min(18, Math.max(star.distance_ly * 0.18, 3)));
  controls.target.copy(target);
  camera.position.copy(target.clone().add(direction.multiplyScalar(distance)));
  camera.updateProjectionMatrix();
  controls.update();

  distanceRange.value = String(Math.max(Number(distanceRange.value), Math.ceil(star.distance_ly)));
  if (star.apparent_magnitude !== null) {
    magRange.value = String(Math.max(Number(magRange.value), star.apparent_magnitude));
  }
  labelsEnabled = true;
  nameLabelsButton.classList.add("active");
  rebuildGeometry();
}

function searchStars(query) {
  const normalized = query.trim().toLowerCase();
  if (!normalized) {
    return [];
  }
  const matches = [];
  for (const star of stars) {
    const primaryNames = [star.common_name, star.constellation_name].filter(Boolean).map((name) => name.toLowerCase());
    const aliases = [star.catalog_name, star.source_id ? `Gaia DR3 ${star.source_id}` : null, ...(star.aliases || [])]
      .filter(Boolean)
      .map((name) => name.toLowerCase());
    const haystack = searchableText(star);
    let score = Infinity;
    if (primaryNames.some((name) => name === normalized)) {
      score = 0;
    } else if (primaryNames.some((name) => name.startsWith(normalized))) {
      score = 1;
    } else if (aliases.some((name) => name === normalized)) {
      score = 2;
    } else if (aliases.some((name) => name.startsWith(normalized))) {
      score = 3;
    } else if (haystack.includes(normalized)) {
      score = 4;
    }
    if (!Number.isFinite(score)) {
      continue;
    }
    matches.push({ star, score });
  }
  matches.sort((left, right) => left.score - right.score || left.star.distance_ly - right.star.distance_ly);
  return matches.map((match) => match.star).slice(0, 20);
}

function runSearch() {
  const [match] = searchStars(searchInput.value);
  if (!match) {
    dataStats.textContent = `Ingen träff för "${searchInput.value}".`;
    return;
  }
  focusStar(match);
}

function updateSearchSuggestions() {
  const matches = searchStars(searchInput.value).slice(0, 8);
  searchSuggestions.innerHTML = "";
  for (const star of matches) {
    const option = document.createElement("option");
    option.value = displayName(star);
    searchSuggestions.appendChild(option);
  }
}

function frame() {
  controls.update();
  renderer.render(scene, camera);
  renderLabels();
  requestAnimationFrame(frame);
}

function onResize() {
  camera.aspect = window.innerWidth / window.innerHeight;
  camera.updateProjectionMatrix();
  renderer.setSize(window.innerWidth, window.innerHeight);
}

async function loadStarChunks() {
  try {
    const manifestResponse = await fetch("./data/manifest.json", { cache: "no-cache" });
    if (!manifestResponse.ok) {
      throw new Error("manifest saknas");
    }
    const manifest = await manifestResponse.json();
    const chunks = await Promise.all(
      manifest.chunks.map(async (chunkPath) => {
        const response = await fetch(`./data/${chunkPath}`, { cache: "no-cache" });
        if (!response.ok) {
          throw new Error(`kunde inte läsa ${chunkPath}`);
        }
        return (await response.json()).stars;
      }),
    );
    return { stars: chunks.flat(), manifest };
  } catch {
    const response = await fetch("./data/stars.json", { cache: "no-cache" });
    if (!response.ok) {
      throw new Error(`Kunde inte läsa ./data/stars.json (${response.status})`);
    }
    const payload = await response.json();
    return { stars: payload.stars, manifest: payload.manifest || payload };
  }
}

function initWorker() {
  if (!window.Worker) {
    return;
  }
  filterWorker = new Worker("./filterWorker.js");
  filterWorker.onmessage = (event) => {
    const message = event.data;
    if (message.type === "filterResult" && message.requestId === filterRequestId) {
      applyFilteredIndices(message.indices);
    }
  };
  filterWorker.postMessage({
    type: "init",
    rows: stars.map((star, index) => ({
      index,
      apparent_magnitude: star.apparent_magnitude,
      distance_ly: star.distance_ly,
      distance_reliable: Boolean(star.distance_reliable),
      has_label: Boolean(star.common_name || star.constellation_name),
      has_common_name: Boolean(star.common_name),
    })),
  });
}

async function loadStars() {
  const loaded = await loadStarChunks();
  stars = loaded.stars;
  updateRanges();
  initWorker();
  rebuildGeometry();
  const generated = loaded.manifest?.generatedAt ? new Date(loaded.manifest.generatedAt).toLocaleString("sv-SE") : "okänd tid";
  const chunkInfo = loaded.manifest?.chunks ? `${loaded.manifest.chunks.length} chunks` : "fallbackfil";
  summary.textContent = `${stars.length.toLocaleString("sv-SE")} poster laddade från ${chunkInfo}. Lokal export genererad ${generated}.`;
}

magRange.addEventListener("input", rebuildGeometry);
distanceRange.addEventListener("input", rebuildGeometry);
earthVisibilityButton.addEventListener("click", () => {
  earthVisibilityEnabled = !earthVisibilityEnabled;
  earthVisibilityButton.classList.toggle("active", earthVisibilityEnabled);
  rebuildGeometry();
});
nameLabelsButton.addEventListener("click", () => {
  labelsEnabled = !labelsEnabled;
  nameLabelsButton.classList.toggle("active", labelsEnabled);
  renderLabels();
});
labelFilterButton.addEventListener("click", () => {
  if (labelFilter === "all") {
    labelFilter = "labelable";
    trivialOnlyLabels = false;
    labelFilterButton.textContent = "Bara namngivna";
    labelFilterButton.classList.add("highlight");
  } else if (labelFilter === "labelable") {
    labelFilter = "trivial";
    trivialOnlyLabels = true;
    labelFilterButton.textContent = "Bara trivialnamn";
  } else {
    labelFilter = "all";
    trivialOnlyLabels = false;
    labelFilterButton.textContent = "Alla namn";
    labelFilterButton.classList.remove("highlight");
  }
  rebuildGeometry();
});
distanceQualityButton.addEventListener("click", () => {
  reliableDistanceOnly = !reliableDistanceOnly;
  distanceQualityButton.classList.toggle("active", reliableDistanceOnly);
  distanceQualityButton.textContent = reliableDistanceOnly ? "Visa även osäkra avstånd" : "Dölj osäkra avstånd";
  updateRanges();
  rebuildGeometry();
});
searchButton.addEventListener("click", runSearch);
searchInput.addEventListener("input", updateSearchSuggestions);
searchInput.addEventListener("keydown", (event) => {
  if (event.key === "Enter") {
    runSearch();
  }
});
window.addEventListener("pointermove", pickStar);
window.addEventListener("resize", onResize);

loadStars().catch((error) => {
  summary.innerHTML = `<span class="error">${error.message}. Kör python3 scripts/export_web_data.py först.</span>`;
});
frame();
