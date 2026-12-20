// NYC enactments, separate from the edition body. Source pages are recorded per provision.
export const amendments = {
  "9538": {
    "code": "AC",
    "section": "28-304.6.6.2",
    "date": "2027-01-01",
    "filing": false,
    "law": 42,
    "clause": 152,
    "text": "§28-304.6.6.2 Periodic inspection repair. All defects as found in such periodic inspection report shall be corrected within 90 days after the date of test. The department may grant one extension of 45 days upon submission of an application by the owner demonstrating a practical difficulty in complying within the 90-day timeframe. An affirmation of correction shall be filed within 14 days of the date of correction.",
    "url": "https://www.nyc.gov/assets/buildings/local_laws/ll42of2026.pdf#page=88"
  },
  "9540": {
    "code": "AC",
    "section": "28-304.8",
    "date": "2027-01-01",
    "filing": false,
    "law": 42,
    "clause": 152,
    "text": "§28-304.8 Fees. Every owner of elevators and other devices shall pay to the department a report filing fee for each elevator or device, and a fee for each extension request pursuant to sections 28-304.6.6.1 and 28-304.6.6.2 in the amount prescribed by the department’s rules.",
    "url": "https://www.nyc.gov/assets/buildings/local_laws/ll42of2026.pdf#page=88"
  },
  "7122": {
    "code": "BC",
    "section": "G307.2",
    "date": "2028-01-01",
    "filing": false,
    "law": 12,
    "clause": 3,
    "text": "G307.2.1 10-year rainfall flood risk area. Above-ground tanks in the 10-year rainfall flood risk area, as defined in Section 24-809 of the Administrative Code, shall be elevated not less than 2 feet (610 mm) above the adjacent ground surface. Exception: An in-kind replacement of an existing above-ground tank located in a cellar or basement shall not be required to be elevated.",
    "url": "https://www.nyc.gov/assets/buildings/local_laws/ll12of2026.pdf#page=2"
  },
  "7123": {
    "code": "BC",
    "section": "G307.3",
    "date": "2028-01-01",
    "filing": false,
    "law": 12,
    "clause": 4,
    "text": "G307.3.1 10-year rainfall flood risk area. Tank inlets, fill openings, outlets, and vents in the 10-year rainfall flood risk area, as defined in Section 24-809 of the Administrative Code, shall be elevated not less than 2 feet (610 mm) above the adjacent ground surface. Exception: An in-kind replace of such tank inlets, fill openings, outlets, and vents located in a cellar or basement shall not be required to be elevated.",
    "url": "https://www.nyc.gov/assets/buildings/local_laws/ll12of2026.pdf#page=3"
  },
  "10248": {
    "code": "MC",
    "section": "107.5",
    "date": "2028-01-01",
    "filing": false,
    "law": 12,
    "clause": 5,
    "text": "107.5 Fuel-burning and fuel-oil storage equipment plans. Construction documents for fuel-burning and fuel-oil storage equipment shall contain plans that include the following data and information: 1. Diagrams of all distribution piping, including vent and fill piping for oil systems, and all safety cut-off and relief devices and valves in piping; indications of the sizes of distribution piping to be used and the fire-resistive ratings of the shafts or spaces containing distribution piping where required to be fire rated. 2. Diagrammatic floor plans showing the size, location, material for all fuel oil and transfer distribution piping and related equipment. 3. Floor plans or partial floor plans showing the location, operating pressure, layout, size, and listing information for all fuel-burning equipment, tanks, vents, and chimneys. The plans shall also indicate the method or means of providing air to the equipment space, including duct and opening sizes or means of direct venting. 4. Plans indicating the location and type of any relevant smoke and heat detectors, alarm and fire extinguishing systems. 5. Seismic protection and restraint details for piping and equipment as required by Chapter 16 of the New York City Building Code. 6. Details indicating the location, size and materials for all breechings; the thickness and type of insulation materials; and the clearances from combustible walls, partitions, and ceiling; and the fire-resistive ratings of rooms and spaces containing the equipment. 7. Details describing the type, material, listing information, height, and termination distances to adjacent proper-ties and structures for chimneys and vents. 8. Details showing structural supports for fuel-burning equipment where required. 9. A statement as to the kind or grade of fuel to be used. 10. Plans indicating the location, arrangement, size, load, and maximum capacity of the burning, storage and fuel-pumping equipment. 11. In special flood hazard areas, and in 10-year rainfall flood risk areas as defined in Section 24-809 of the Administrative Code, construction documents shall comply with Appendix G of the New York City Building Code",
    "url": "https://www.nyc.gov/assets/buildings/local_laws/ll12of2026.pdf#page=3"
  },
  "2979": {
    "code": "BC",
    "section": "1204.2",
    "date": "2030-06-01",
    "filing": true,
    "law": 23,
    "clause": 4,
    "text": "1204.2 Air conditioning. Interior spaces intended for human occupancy that are provided with air conditioning shall be provided with active or passive systems that are capable of maintaining 78°F (26°C) at 50-percent relative humidity when the outdoor air temperature is 89°F (32°C) and the coincident wet bulb temperature is 73°F (23°C). Interior spaces without air conditioning shall be provided with mechanical or natural ventilation in compliance with other subsections of this code. Covered dwellings as defined in Section 27-2030 of the Administrative Code must comply with Section 1204.2.1. 1204.2.1 Air Conditioning in Covered Rooms. A covered room, as defined in Section 27-2030 of the Administrative Code, shall be provided with active or passive systems that are capable of maintaining a maximum space temperature in accordance with the requirements of ASHRAE 55 and a maximum space relative humidity in accordance with the requirements of ASHRAE 62.1. Interior spaces without air conditioning that are not intended for human occupancy shall be provided with mechanical or natural ventilation in compliance with other subsections of this code.",
    "url": "https://www.nyc.gov/assets/buildings/local_laws/ll23of2026.pdf#page=11"
  },
  "2980": {
    "code": "BC",
    "section": "1204.2.1",
    "date": "2030-06-01",
    "filing": true,
    "law": 23,
    "clause": 4,
    "text": "1204.2.1 Air Conditioning in Covered Rooms. A covered room, as defined in Section 27-2030 of the Administrative Code, shall be provided with active or passive systems that are capable of maintaining a maximum space temperature in accordance with the requirements of ASHRAE 55 and a maximum space relative humidity in accordance with the requirements of ASHRAE 62.1. Interior spaces without air conditioning that are not intended for human occupancy shall be provided with mechanical or natural ventilation in compliance with other subsections of this code.",
    "url": "https://www.nyc.gov/assets/buildings/local_laws/ll23of2026.pdf#page=11"
  }
};

export function nycDay(now = new Date()) {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: "America/New_York", year: "numeric", month: "2-digit", day: "2-digit"
  }).formatToParts(now);
  const value = type => parts.find(part => part.type === type).value;
  return [value("year"), value("month"), value("day")].join("-");
}

export function amendmentStatus(rule, asOf = nycDay(), filing = "") {
  const valid = s => /^\d{4}-\d{2}-\d{2}$/.test(s) && Number.isFinite(Date.parse(s))
    && new Date(s).toISOString().slice(0,10) === s;
  if (!valid(asOf) || (rule.filing && filing && !valid(filing))) return "Check the date";
  if (asOf < rule.date) return "Scheduled amendment";
  if (rule.filing) {
    if (!filing) return "Filing date required";
    if (filing < rule.date) return "Filing predates this amendment";
    if (filing > asOf) return "Filing is in the future";
    return "Filing meets the date condition";
  }
  return "Effective date reached";
}

export function amendmentDisclosure(section, prefix) {
  const rule = amendments[section.id];
  if (!rule || rule.code !== prefix || rule.section !== section.sectionNumber) return null;
  const details = document.createElement("details");
  details.className = "code-amendment";
  const append = (tag, text) => {
    const element = document.createElement(tag);
    element.textContent = text;
    details.append(element);
    return element;
  };
  const summary = append("summary", "");
  let input;
  function update() {
    const status = amendmentStatus(rule, nycDay(), input?.value);
    summary.textContent = status + " · " + rule.date;
  }
  if (rule.filing) {
    const label = append("label","Construction document approval filing date ");
    input = document.createElement("input");
    input.type = "date";
    label.append(input);
    input.addEventListener("input", update);
  }
  const source = append("a", "Local Law " + rule.law + " of 2026 §" + rule.clause + " ↗");
  source.href = rule.url;
  source.target = "_blank";
  source.rel = "noopener noreferrer";
  append("p", rule.text.replace(/ (?:Exception:|(?=\d{1,2}\. [A-Z]))/g, match => "\n\n" + match.trim()));
  details.addEventListener("toggle", update);
  update();
  return details;
}
