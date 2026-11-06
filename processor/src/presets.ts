export type LabelPreset = {
  id: string;
  name: string;
  names: {
    livingRoom: string;
    diningRoom: string;
    kitchen: string;
    bedroom: string;
    bathroom: string;
    unidentified: string;
    ensuite: string;
    laundry: string;
    hall: string;
    robe: string;
  };
  numberBedrooms: boolean;
  heuristics: {
    ensuite: boolean;
    laundryFromWasher: boolean;
    walkInRobe: boolean;
    hall: boolean;
  };
};

export const beleefAu: LabelPreset = {
  id: "beleef-au",
  name: "Beleef Australia",
  names: {
    livingRoom: "Living",
    diningRoom: "Dining",
    kitchen: "Kitchen",
    bedroom: "Bed",
    bathroom: "Bath",
    unidentified: "Room",
    ensuite: "Ens",
    laundry: "Laundry",
    hall: "Hall",
    robe: "WIR",
  },
  numberBedrooms: true,
  heuristics: { ensuite: true, laundryFromWasher: true, walkInRobe: true, hall: true },
};

export const beleefFull: LabelPreset = {
  id: "beleef-full",
  name: "Beleef full names",
  names: {
    livingRoom: "Living",
    diningRoom: "Dining",
    kitchen: "Kitchen",
    bedroom: "Bedroom",
    bathroom: "Bathroom",
    unidentified: "Room",
    ensuite: "Ensuite",
    laundry: "Laundry",
    hall: "Hall",
    robe: "Walk-in robe",
  },
  numberBedrooms: true,
  heuristics: { ensuite: true, laundryFromWasher: true, walkInRobe: true, hall: true },
};

const PRESETS = [beleefAu, beleefFull];

export function getPreset(id: string | undefined): LabelPreset {
  return PRESETS.find((p) => p.id === id) ?? beleefAu;
}

export function listPresets(): { id: string; name: string }[] {
  return PRESETS.map((p) => ({ id: p.id, name: p.name }));
}

export const ROOM_SUGGESTIONS = [
  "Living",
  "Dining",
  "Kitchen",
  "Bed 1",
  "Bed 2",
  "Bed 3",
  "Bath",
  "Ens",
  "Laundry",
  "Hall",
  "WIR",
  "Study",
  "Garage",
];
