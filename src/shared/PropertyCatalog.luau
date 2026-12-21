--!strict
-- PropertyCatalog.luau
-- Buyable properties and business progression tiers for Trades.

export type PropertyDefinition = {
	id: string,
	name: string,
	tier: number,
	cost: number,
	requiredReputation: number,
	passiveRetainerPerCycle: number,
	partsDiscountPct: number,
	summary: string,
	rentPerWeek: number?,
	owned: boolean?,
	isRented: boolean?,
	garageCapacity: number?,
}

local PropertyCatalog = {}

local PROPERTIES: { PropertyDefinition } = {
	{
		id = "oakwood_rented_flat",
		name = "Oakwood Rented Flat",
		tier = 1,
		cost = 0,
		rentPerWeek = 180,
		owned = false,
		isRented = true,
		garageCapacity = 1,
		requiredReputation = 0,
		passiveRetainerPerCycle = 0,
		partsDiscountPct = 0,
		summary = "Your trusty mobile workbench for domestic call-outs across the starter district.",
	},
	{
		id = "lockup_garage",
		name = "Lock-Up Garage",
		tier = 2,
		cost = 18000,
		requiredReputation = 50,
		passiveRetainerPerCycle = 180,
		partsDiscountPct = 15,
		summary = "Bulk cable & RCBO storage, wholesale parts discount, and domestic rewire contracts.",
	},
	{
		id = "workshop_office",
		name = "Workshop & Office",
		tier = 3,
		cost = 45000,
		requiredReputation = 200,
		passiveRetainerPerCycle = 620,
		partsDiscountPct = 22,
		summary = "Commercial retail tenders, 3-phase test bench, dispatch board, and apprentice bays.",
	},
	{
		id = "commercial_depot",
		name = "Commercial Depot",
		tier = 4,
		cost = 95000,
		requiredReputation = 550,
		passiveRetainerPerCycle = 1950,
		partsDiscountPct = 30,
		summary = "Industrial plant & backup generator contracts, fleet vans, and co-op tenders.",
	},
	{
		id = "engineering_hq",
		name = "Engineering HQ",
		tier = 5,
		cost = 250000,
		requiredReputation = 1200,
		passiveRetainerPerCycle = 5400,
		partsDiscountPct = 40,
		summary = "City-wide municipal contracts, district substations, PLC automation, and R&D.",
	},
}

local BY_ID: { [string]: PropertyDefinition } = {}
for _, prop in ipairs(PROPERTIES) do
	BY_ID[prop.id] = prop
end

function PropertyCatalog.GetAll(): { PropertyDefinition }
	return PROPERTIES
end

function PropertyCatalog.GetById(propertyId: string): PropertyDefinition?
	return BY_ID[propertyId]
end

return PropertyCatalog
