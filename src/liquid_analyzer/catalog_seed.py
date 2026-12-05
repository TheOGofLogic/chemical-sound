"""Seed builder for the versioned 100+ liquid class & composition-family catalog (LSL-1.0).

Every entry starts with `validation_status = "UNMEASURED_CATALOG_ONLY"` and `distribution_model = None`.
A catalog listing never creates an acoustic-to-chemical association; only Stage 1 verified physical
measurements collected under a specific AcquisitionConfig can attach a bounded statistical model
and promote an entry to `VALIDATED_DEPLOYABLE`.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any


def _entry(
    entry_id: str,
    display_name: str,
    family_id: str,
    entry_kind: str,
    typical_formula: str,
    typical_constituents: list[dict[str, str]],
    concentration_range: str,
    variants: list[str],
    interferents: list[str],
    nominal_note: str,
) -> dict[str, Any]:
    return {
        "entry_id": entry_id,
        "display_name": display_name,
        "family_id": family_id,
        "entry_kind": entry_kind,
        "known_reference_description": {
            "typical_formula": typical_formula,
            "typical_constituents": typical_constituents,
            "nominal_concentration_note": nominal_note,
            "disclaimer": (
                "Reference description typically associated with this library class. "
                "Does NOT represent a direct chemical composition measurement of this sample."
            ),
        },
        "concentration_range": concentration_range,
        "known_variants_and_mixtures": variants,
        "known_interferents": interferents,
        "temperature_c_range": [18.0, 28.0],
        "acquisition_config_id": None,
        "algorithm_version": "LSL-1.0.0",
        "validation_status": "UNMEASURED_CATALOG_ONLY",
        "verified_sample_refs": [],
        "distribution_model": None,
        "quantitative_estimator": None,
        "validation_metrics": None,
    }


def build_100plus_catalog_entries() -> list[dict[str, Any]]:
    """Return 108 structured liquid classes & composition families (all initially UNMEASURED_CATALOG_ONLY)."""
    entries: list[dict[str, Any]] = []

    def add_group(
        family_id: str,
        entry_kind: str,
        rows: list[tuple[str, str, str, str, str, list[str], list[str]]],
    ) -> None:
        for eid, name, formula, primary_comp, conc_range, variants, interferents in rows:
            entries.append(
                _entry(
                    entry_id=eid,
                    display_name=name,
                    family_id=family_id,
                    entry_kind=entry_kind,
                    typical_formula=formula,
                    typical_constituents=[{"name": primary_comp, "role": "Reference constituent"}],
                    concentration_range=conc_range,
                    variants=variants,
                    interferents=interferents,
                    nominal_note=f"Reference class family '{family_id}'; typical range: {conc_range}.",
                )
            )

    # 1. Pure Waters & Aqueous Baselines (8)
    add_group(
        "AQUEOUS_WATER",
        "PURE_SUBSTANCE",
        [
            ("H2O_DIST", "Distilled / Deionized Water", "H2O", "Water (H2O)", "99.9%+ H2O", ["Milli-Q", "Distilled"], ["Tap water", "Dilute vinegar", "Low-salinity water"]),
            ("H2O_TAP", "Municipal Tap Water", "H2O + trace minerals", "Water + dissolved minerals", "TDS 50–500 ppm", ["Hard tap", "Soft tap"], ["Distilled water", "Spring water"]),
            ("H2O_SPRING", "Mineral / Spring Water", "H2O + Ca2+/Mg2+/HCO3-", "Water + mineral ions", "TDS 100–1500 ppm", ["Still mineral"], ["Tap water", "Distilled water"]),
            ("H2O_SPARKLING", "Carbonated / Sparkling Water", "H2O + CO2(aq)", "Water + dissolved CO2", "3–8 g/L CO2", ["Seltzer", "Club soda"], ["Tonic water", "Clear soda"]),
            ("H2O_HEAVY", "Deuterium Oxide (Heavy Water)", "D2O", "Deuterium oxide", "99%+ D2O", ["NMR grade D2O"], ["Distilled water"]),
            ("H2O_H2O2_3PCT", "Hydrogen Peroxide (3% Aqueous)", "H2O + H2O2", "Water + 3% H2O2", "2.5–3.5% w/w H2O2", ["Stabilized OTC 3%"], ["Distilled water", "Sparkling water"]),
            ("H2O_H2O2_10PCT", "Hydrogen Peroxide (6–12% Aqueous)", "H2O + H2O2", "Water + H2O2", "6–12% w/w H2O2", ["Cosmetic/lab peroxide"], ["3% H2O2", "Water"]),
            ("H2O_BOILED_DEGASSED", "Degassed Water", "H2O (degassed)", "De-aerated water", "99.9%+ H2O, low O2", ["Boiled/vacuum degassed"], ["Distilled water"]),
        ],
    )

    # 2. Saltwater & Inorganic Electrolyte Families (12)
    add_group(
        "AQUEOUS_ELECTROLYTES",
        "CONCENTRATION_FAMILY",
        [
            ("NACL_AQ_ISOTONIC", "Isotonic Saline (0.9% NaCl)", "H2O + NaCl", "Water + Sodium Chloride", "0.85–0.95% w/w NaCl", ["Medical saline"], ["Tap water", "Dilute KCl"]),
            ("NACL_AQ_LOW", "Low-Salinity Saltwater (1–3% NaCl)", "H2O + NaCl", "Water + Sodium Chloride", "1–3% w/w NaCl", ["Brackish water"], ["Seawater", "Dilute sucrose"]),
            ("NACL_AQ_SEAWATER", "Seawater / 3.5% NaCl Family", "H2O + NaCl + sea salts", "Water + sea salts", "3.0–4.0% w/w salinity", ["Ocean water", "Artificial seawater"], ["Low-salinity NaCl", "MgSO4 solution"]),
            ("NACL_AQ_BRINE_MED", "Medium Brine (5–15% NaCl)", "H2O + NaCl", "Water + Sodium Chloride", "5–15% w/w NaCl", ["Pickling brine"], ["CaCl2 brine", "Sugar syrup"]),
            ("NACL_AQ_BRINE_SAT", "Saturated NaCl Brine (20–26% NaCl)", "H2O + NaCl", "Water + Sodium Chloride", "20–26% w/w NaCl", ["Saturated halite brine"], ["CaCl2 solution"]),
            ("KCL_AQ_FAMILY", "Potassium Chloride Solution", "H2O + KCl", "Water + KCl", "1–20% w/w KCl", ["Electrode storage KCl"], ["NaCl solution"]),
            ("CACL2_AQ_FAMILY", "Calcium Chloride Brine", "H2O + CaCl2", "Water + CaCl2", "5–35% w/w CaCl2", ["De-icing brine"], ["NaCl brine", "MgCl2 brine"]),
            ("MGSO4_AQ_FAMILY", "Magnesium Sulfate (Epsom) Solution", "H2O + MgSO4", "Water + MgSO4", "2–25% w/w MgSO4", ["Epsom bath solution"], ["NaCl solution", "Na2SO4 solution"]),
            ("NAHCO3_AQ_FAMILY", "Sodium Bicarbonate Solution", "H2O + NaHCO3", "Water + Baking Soda", "1–8% w/w NaHCO3", ["Alkaline buffer"], ["Dilute NaCl", "Tap water"]),
            ("NA2CO3_AQ_FAMILY", "Sodium Carbonate Solution", "H2O + Na2CO3", "Water + Washing Soda", "2–15% w/w Na2CO3", ["Soda ash solution"], ["NaHCO3 solution", "NaOH dilute"]),
            ("NAOCL_BLEACH_FAMILY", "Sodium Hypochlorite (Household Bleach)", "H2O + NaOCl", "Water + NaOCl", "3–8.25% w/w NaOCl", ["Laundry bleach"], ["Medium NaCl brine"]),
            ("NH4OH_AQ_FAMILY", "Aqueous Ammonia Solution", "H2O + NH3", "Water + Ammonia", "2–10% w/w NH3", ["Household ammonia"], ["Water", "Dilute ethanol"]),
        ],
    )

    # 3. Alcohols & Alcohol-Water Binary Mixture Families (14)
    add_group(
        "ALCOHOLS_AND_MIXTURES",
        "MIXTURE_FAMILY",
        [
            ("ETOH_PURE", "Anhydrous / 99%+ Ethanol", "C2H5OH", "Ethanol", "99–100% v/v ethanol", ["200-proof ethanol"], ["Methanol", "Isopropanol"]),
            ("ETOH_95_AZEOTROPE", "Rectified Spirit (95% Ethanol)", "C2H5OH + H2O", "Ethanol + Water", "94–96% v/v ethanol", ["190-proof spirit"], ["Anhydrous ethanol", "Isopropanol 91%"]),
            ("ETOH_70_DISINFECTANT", "Ethanol–Water (70% v/v)", "C2H5OH + H2O", "Ethanol + Water", "65–75% v/v ethanol", ["70% lab ethanol"], ["Isopropanol 70%"]),
            ("ETOH_40_SPIRIT", "Ethanol–Water (35–45% v/v / Spirits)", "C2H5OH + H2O", "Ethanol + Water", "35–45% v/v ethanol", ["Vodka", "Gin", "White rum"], ["20–30% ethanol (non-monotonic c curve)"]),
            ("ETOH_20_FORTIFIED", "Ethanol–Water (15–25% v/v)", "C2H5OH + H2O", "Ethanol + Water", "15–25% v/v ethanol", ["Sake", "Fortified base"], ["40% ethanol (sound-speed ambiguity zone)"]),
            ("ETOH_12_WINE_BASE", "Ethanol–Water (8–15% v/v)", "C2H5OH + H2O", "Ethanol + Water", "8–15% v/v ethanol", ["Dry wine alcohol range"], ["Water", "Dilute sugar solution"]),
            ("ETOH_05_BEER_BASE", "Ethanol–Water (3–7% v/v)", "C2H5OH + H2O", "Ethanol + Water", "3–7% v/v ethanol", ["Light beer range"], ["Water", "Dilute vinegar"]),
            ("IPA_PURE", "Isopropyl Alcohol (99% IPA)", "C3H8O", "Isopropanol", "98–100% v/v IPA", ["Electronics-grade IPA"], ["Ethanol 99%", "n-Propanol"]),
            ("IPA_91_AQ", "Isopropyl Alcohol (91% Aqueous)", "C3H8O + H2O", "Isopropanol + Water", "89–92% v/v IPA", ["Pharmacy 91% IPA"], ["Ethanol 95%", "IPA 70%"]),
            ("IPA_70_AQ", "Isopropyl Alcohol (70% Rubbing Alcohol)", "C3H8O + H2O", "Isopropanol + Water", "68–72% v/v IPA", ["OTC rubbing alcohol"], ["Ethanol 70%"]),
            ("MEOH_PURE", "Methanol (Pure)", "CH3OH", "Methanol", "99%+ methanol", ["Lab methanol"], ["Ethanol", "Acetone"]),
            ("MEOH_AQ_FAMILY", "Methanol–Water Mixtures", "CH3OH + H2O", "Methanol + Water", "10–90% v/v methanol", ["Windshield fluid base"], ["Ethanol–water mixtures"]),
            ("PROPYLENE_GLYCOL_PURE", "Propylene Glycol (USP)", "C3H8O2", "1,2-Propanediol", "99%+ propylene glycol", ["Food/pharma PG"], ["Ethylene glycol", "Glycerol–water"]),
            ("GLYCEROL_AQ_FAMILY", "Glycerol / Glycerin & Aqueous Family", "C3H8O3 (+ H2O)", "Glycerol", "10–100% w/w glycerol", ["Pure glycerin", "Glycerol–water"], ["Corn syrup", "Propylene glycol"]),
        ],
    )

    # 4. Organic Acids & Vinegar Families (10)
    add_group(
        "ORGANIC_ACIDS_VINEGARS",
        "CONCENTRATION_FAMILY",
        [
            ("VIN_WHITE_5PCT", "Distilled White Vinegar (5% Acetic)", "H2O + CH3COOH", "Water + Acetic Acid", "4.5–5.5% w/v acetic acid", ["Household white vinegar"], ["Distilled water", "Citric acid 5%"]),
            ("VIN_CLEANING_10PCT", "Cleaning / Pickling Vinegar (6–10%)", "H2O + CH3COOH", "Water + Acetic Acid", "6–10% w/v acetic acid", ["Cleaning vinegar"], ["White vinegar 5%", "Saline"]),
            ("VIN_APPLE_CIDER", "Apple Cider Vinegar", "H2O + CH3COOH + malic", "Water + Acetic/Malic acids", "4.5–5.5% acidity", ["Filtered ACV", "Unfiltered ACV"], ["White vinegar", "Iced tea"]),
            ("VIN_BALSAMIC", "Balsamic Vinegar", "H2O + CH3COOH + grape must", "Acetic acid + sugars/must", "6% acidity + high solids", ["Modena balsamic"], ["Soy sauce", "Molasses dilution"]),
            ("VIN_RICE", "Rice Vinegar", "H2O + CH3COOH", "Water + Acetic Acid", "4–4.5% acidity", ["Unseasoned rice vinegar"], ["White vinegar", "Water"]),
            ("ACETIC_GLACIAL", "Glacial Acetic Acid", "CH3COOH", "Acetic acid", "99%+ acetic acid", ["Lab glacial acetic"], ["Ethanol", "Ethyl acetate"]),
            ("CITRIC_AQ_FAMILY", "Citric Acid Aqueous Solution", "H2O + C6H8O7", "Water + Citric Acid", "1–30% w/w citric acid", ["Descaler solution"], ["Lemon juice", "Vinegar"]),
            ("LACTIC_AQ_FAMILY", "Lactic Acid Aqueous Solution", "H2O + C3H6O3", "Water + Lactic Acid", "5–88% w/w lactic acid", ["Food acidulant"], ["Citric acid", "Glycerol–water"]),
            ("PHOSPHORIC_AQ_DILUTE", "Dilute Phosphoric Acid", "H2O + H3PO4", "Water + Phosphoric Acid", "1–25% w/w H3PO4", ["Acidulant/rust converter"], ["Citric acid", "Brine"]),
            ("LEMON_LIME_JUICE", "Lemon / Lime Juice", "H2O + citric acid", "Water + 4–6% citric acid", "4–6% citric acid", ["Fresh lemon", "Bottled lime"], ["Citric acid solution", "Vinegar"]),
        ],
    )

    # 5. Sugars, Syrups & Carbohydrate Solutions (10)
    add_group(
        "SUGARS_AND_SYRUPS",
        "CONCENTRATION_FAMILY",
        [
            ("SUC_AQ_LOW", "Dilute Sucrose Solution (5–15% Brix)", "H2O + C12H22O11", "Water + Sucrose", "5–15% w/w sucrose", ["Sweetened beverage base"], ["Fruit juice", "Saline"]),
            ("SUC_AQ_MED", "Medium Sucrose Solution (20–40% Brix)", "H2O + C12H22O11", "Water + Sucrose", "20–40% w/w sucrose", ["Light syrup"], ["Glucose solution", "Medium brine"]),
            ("SUC_SIMPLE_SYRUP", "Simple Syrup (50–65% Brix)", "H2O + C12H22O11", "Water + Sucrose", "50–65% w/w sucrose", ["1:1 and 2:1 simple syrup"], ["Maple syrup", "Agave nectar"]),
            ("GLUCOSE_AQ_FAMILY", "D-Glucose (Dextrose) Solution", "H2O + C6H12O6", "Water + Glucose", "5–40% w/w glucose", ["Dextrose standard"], ["Sucrose solution", "Fructose solution"]),
            ("FRUCTOSE_AQ_FAMILY", "Fructose Aqueous Solution", "H2O + C6H12O6", "Water + Fructose", "5–50% w/w fructose", ["HFCS base"], ["Glucose solution", "Sucrose solution"]),
            ("MALTOSE_AQ_FAMILY", "Maltose / Wort Solution", "H2O + C12H22O11", "Water + Maltose", "5–30% w/w maltose", ["Brewing wort"], ["Sucrose solution", "Glucose solution"]),
            ("HONEY_RAW", "Honey (Liquid)", "Fructose + Glucose + H2O", "Invert sugars + 16–20% H2O", "78–84% Brix", ["Clover honey", "Wildflower honey"], ["Corn syrup", "Glycerol"]),
            ("MAPLE_SYRUP", "Maple Syrup", "H2O + Sucrose", "Sucrose + 33% H2O", "66–68% Brix", ["Grade A amber/dark"], ["Simple syrup", "Agave nectar"]),
            ("CORN_SYRUP", "Corn Syrup (Light / Dark)", "Glucose polymers + H2O", "Maltose/glucose + H2O", "75–82% solids", ["Light corn syrup"], ["Honey", "Glycerol"]),
            ("AGAVE_NECTAR", "Agave Syrup", "Fructose + H2O", "Fructose + 25% H2O", "72–76% Brix", ["Blue agave"], ["Maple syrup", "Simple syrup"]),
        ],
    )

    # 6. Lipids, Edible Oils & Hydrocarbon Oils (12)
    add_group(
        "OILS_AND_LIPIDS",
        "MIXTURE_FAMILY",
        [
            ("OIL_OLIVE", "Olive Oil (Extra Virgin / Refined)", "Triglycerides (oleic)", "Plant triglycerides", "99%+ lipids", ["EVOO", "Light olive oil"], ["Canola oil", "Avocado oil"]),
            ("OIL_CANOLA", "Canola / Rapeseed Oil", "Triglycerides", "Plant triglycerides", "99%+ lipids", ["Refined canola"], ["Vegetable oil", "Sunflower oil"]),
            ("OIL_VEG_SOY", "Soybean / Vegetable Oil", "Triglycerides (linoleic)", "Plant triglycerides", "99%+ lipids", ["Standard vegetable oil"], ["Canola oil", "Corn oil"]),
            ("OIL_SUNFLOWER", "Sunflower Oil", "Triglycerides", "Plant triglycerides", "99%+ lipids", ["High-oleic sunflower"], ["Canola oil", "Corn oil"]),
            ("OIL_CORN", "Corn Oil", "Triglycerides", "Plant triglycerides", "99%+ lipids", ["Refined corn oil"], ["Soybean oil", "Sunflower oil"]),
            ("OIL_PEANUT", "Peanut Oil", "Triglycerides", "Plant triglycerides", "99%+ lipids", ["Refined peanut oil"], ["Olive oil", "Sesame oil"]),
            ("OIL_SESAME", "Sesame Oil", "Triglycerides", "Plant triglycerides", "99%+ lipids", ["Toasted sesame", "Light sesame"], ["Peanut oil", "Olive oil"]),
            ("OIL_AVOCADO", "Avocado Oil", "Triglycerides (oleic)", "Plant triglycerides", "99%+ lipids", ["Refined avocado oil"], ["Olive oil"]),
            ("OIL_COCONUT_LIQUID", "Coconut Oil (Liquid / MCT)", "Medium-chain triglycerides", "MCT triglycerides", "99%+ lipids (>25 C / MCT)", ["Fractionated MCT"], ["Palm oil", "Mineral oil"]),
            ("OIL_CASTOR", "Castor Oil", "Ricinolein triglycerides", "Hydroxylated triglycerides", "99%+ lipids (high viscosity)", ["USP castor oil"], ["Silicone oil", "Glycerol"]),
            ("OIL_MINERAL", "Mineral Oil (Paraffinic)", "CnH2n+2 alkanes", "Refined hydrocarbons", "99%+ white mineral oil", ["USP mineral oil", "Baby oil"], ["Vegetable oil", "Silicone oil"]),
            ("OIL_SILICONE", "Silicone Oil (PDMS)", "(C2H6OSi)n", "Polydimethylsiloxane", "10–1000 cSt PDMS", ["Low/med viscosity PDMS"], ["Mineral oil", "Castor oil"]),
        ],
    )

    # 7. Dairy & Colloidal Emulsions (10)
    add_group(
        "DAIRY_AND_EMULSIONS",
        "MIXTURE_FAMILY",
        [
            ("MILK_WHOLE", "Whole Milk (~3.25% Fat)", "H2O + lactose + casein + fat", "Aqueous dairy emulsion", "3.2–3.8% milkfat", ["Pasteurized whole"], ["2% milk", "Oat milk"]),
            ("MILK_2PCT", "Reduced-Fat Milk (2%)", "H2O + lactose + casein + fat", "Aqueous dairy emulsion", "1.8–2.2% milkfat", ["2% dairy milk"], ["Whole milk", "Skim milk"]),
            ("MILK_SKIM", "Skim / Fat-Free Milk", "H2O + lactose + proteins", "Aqueous protein dispersion", "<0.5% milkfat", ["Nonfat milk"], ["2% milk", "Almond milk"]),
            ("CREAM_HALF_HALF", "Half-and-Half (~10–12% Fat)", "H2O + emulsified milkfat", "Dairy cream emulsion", "10.5–12% milkfat", ["Coffee cream"], ["Whole milk", "Heavy cream"]),
            ("CREAM_HEAVY", "Heavy Whipping Cream (36%+ Fat)", "H2O + emulsified milkfat", "High-fat dairy emulsion", "35–40% milkfat", ["Whipping cream"], ["Half-and-half", "Coconut milk"]),
            ("MILK_ALMOND", "Almond Milk", "H2O + almond emulsion + gums", "Plant-based emulsion", "2–5% almond solids", ["Unsweetened", "Sweetened"], ["Skim milk", "Oat milk"]),
            ("MILK_OAT", "Oat Milk", "H2O + oat starch/beta-glucan", "Plant-based emulsion", "8–12% oat solids", ["Barista oat", "Original oat"], ["Whole milk", "Soy milk"]),
            ("MILK_SOY", "Soy Milk", "H2O + soy protein/lipids", "Plant-based emulsion", "6–10% soy solids", ["Unsweetened", "Vanilla"], ["Whole milk", "Oat milk"]),
            ("MILK_COCONUT", "Coconut Milk (Canned/Beverage)", "H2O + coconut lipids", "Plant lipid emulsion", "5–22% coconut fat", ["Full-fat", "Light"], ["Heavy cream", "Whole milk"]),
            ("BUTTERMILK_KEFIR", "Cultured Buttermilk / Kefir", "H2O + lactic acid + casein", "Fermented dairy emulsion", "pH 4.3–4.6, viscous", ["Cultured buttermilk"], ["Whole milk", "Drinkable yogurt"]),
        ],
    )

    # 8. Juices, Coffees, Teas & Everyday Beverages (12)
    add_group(
        "BEVERAGES_NON_ALCOHOLIC",
        "MIXTURE_FAMILY",
        [
            ("JUICE_ORANGE", "Orange Juice", "H2O + sugars + citric acid", "Citrus juice", "10–12% Brix", ["Pulp-free", "With pulp"], ["Grapefruit juice", "Pineapple juice"]),
            ("JUICE_APPLE", "Apple Juice", "H2O + sugars + malic acid", "Clarified fruit juice", "11–13% Brix", ["Clear apple", "Apple cider"], ["Iced tea", "Sucrose 10%"]),
            ("JUICE_GRAPE", "Grape Juice", "H2O + sugars + tartaric", "Fruit juice + anthocyanins", "15–18% Brix", ["Concord purple", "White grape"], ["Cranberry juice", "Red wine"]),
            ("JUICE_CRANBERRY", "Cranberry Juice Cocktail", "H2O + sugars + organic acids", "Berry juice blend", "10–14% Brix", ["Cocktail", "100% cranberry"], ["Grape juice", "Pomegranate juice"]),
            ("JUICE_TOMATO", "Tomato / Vegetable Juice", "H2O + pulp + NaCl", "Suspended vegetable puree", "5–7% solids + salt", ["Salted tomato"], ["Carrot juice", "Fruit smoothie"]),
            ("COFFEE_BLACK", "Brewed Black Coffee", "H2O + coffee solubles", "Brewed aqueous infusion", "1.1–1.6% TDS", ["Drip", "Americano", "Cold brew"], ["Black tea", "Flat cola"]),
            ("ESPRESSO_SHOT", "Espresso", "H2O + emulsified coffee oils", "Concentrated coffee extraction", "8–12% TDS", ["Single/double shot"], ["Black coffee", "Cold brew concentrate"]),
            ("TEA_BLACK_ICED", "Black Tea / Iced Tea", "H2O + tea polyphenols", "Aqueous botanical infusion", "0.2–0.5% TDS (+ sugar)", ["Unsweetened", "Sweet tea"], ["Apple juice", "Green tea"]),
            ("TEA_GREEN", "Green Tea", "H2O + catechins", "Aqueous botanical infusion", "0.2–0.4% TDS", ["Sencha", "Matcha light"], ["Water", "Black tea"]),
            ("COLA_CARBONATED", "Carbonated Cola", "H2O + CO2 + sugar + H3PO4", "Carbonated soft drink", "10–11% sugar + CO2", ["Regular cola"], ["Diet cola", "Root beer"]),
            ("COLA_DIET", "Diet / Zero-Sugar Cola", "H2O + CO2 + sweeteners", "Low-solids carbonated soda", "<0.5% solids + CO2", ["Aspartame/sucralose cola"], ["Sparkling water", "Regular cola"]),
            ("SPORTS_ELECTROLYTE", "Electrolyte Sports Drink", "H2O + sugars + Na+/K+", "Aqueous sugar-electrolyte", "5–7% carbs + salts", ["Isotonic sports drink"], ["Dilute sucrose", "Fruit juice"]),
        ],
    )

    # 9. Fermented & Distilled Beverages (6)
    add_group(
        "BEVERAGES_ALCOHOLIC",
        "MIXTURE_FAMILY",
        [
            ("WINE_RED", "Red Wine", "H2O + C2H5OH + polyphenols", "Fermented grape wine", "11–15% ABV", ["Cabernet", "Pinot", "Merlot"], ["White wine", "Grape juice"]),
            ("WINE_WHITE", "White Wine", "H2O + C2H5OH + tartaric", "Fermented grape wine", "10–14% ABV", ["Chardonnay", "Sauvignon Blanc"], ["Ethanol 12%", "Apple juice"]),
            ("BEER_LAGER", "Beer / Lager (Carbonated)", "H2O + C2H5OH + maltose + CO2", "Carbonated malt brew", "4–6% ABV + CO2", ["Pilsner", "Pale ale"], ["Hard cider", "Sparkling water"]),
            ("CIDER_HARD", "Hard Apple Cider", "H2O + C2H5OH + malic + CO2", "Fermented apple beverage", "4.5–7% ABV", ["Dry cider", "Sweet cider"], ["Beer", "Apple juice"]),
            ("WHISKEY_BOURBON", "Whiskey / Aged Dark Spirit", "H2O + C2H5OH + oak congeners", "Distilled spirit", "40–50% ABV", ["Bourbon", "Scotch", "Rye"], ["Vodka 40%", "Rum"]),
            ("LIQUEUR_SWEET", "Sweet Liqueur / Cordial", "H2O + C2H5OH + sucrose", "Alcohol–sugar–water ternary", "15–35% ABV + 15–35% sugar", ["Amaretto", "Triple sec"], ["Syrup", "Fortified wine"]),
        ],
    )

    # 10. Solvents, Household, & Condiments (14)
    add_group(
        "SOLVENTS_AND_HOUSEHOLD",
        "MIXTURE_FAMILY",
        [
            ("ACETONE_PURE", "Acetone", "C3H6O", "Propanone", "99%+ acetone", ["Nail polish remover base"], ["Methanol", "Ethyl acetate"]),
            ("ETHYL_ACETATE", "Ethyl Acetate", "C4H8O2", "Ethyl ethanoate", "99%+ ethyl acetate", ["Non-acetone remover"], ["Acetone", "Ethanol"]),
            ("HEXANE_HEPTANE", "Hexane / Heptane (Aliphatic)", "C6H14 / C7H16", "Nonpolar alkane solvent", "99%+", ["Lab n-hexane"], ["Mineral spirits", "Gasoline"]),
            ("TOLUENE_XYLENE", "Toluene / Aromatic Solvent", "C7H8", "Aromatic hydrocarbon", "99%+", ["Lab toluene"], ["Xylene", "Mineral spirits"]),
            ("DMSO_PURE", "Dimethyl Sulfoxide (DMSO)", "(CH3)2SO", "DMSO", "99%+ DMSO", ["Lab solvent"], ["Ethylene glycol", "Water"]),
            ("ETHYLENE_GLYCOL_COOLANT", "Ethylene Glycol / Antifreeze Family", "C2H6O2 (+ H2O)", "Ethylene glycol", "30–100% glycol", ["50/50 coolant", "Concentrate"], ["Propylene glycol", "Glycerol–water"]),
            ("DETERGENT_DISH_CONC", "Liquid Dish Soap (Concentrate)", "H2O + anionic surfactants", "Surfactant gel/liquid", "15–35% surfactant", ["Standard dish soap"], ["Hand soap", "Shampoo"]),
            ("DETERGENT_SOAPY_WATER", "Soapy Water (Dilute Surfactant)", "H2O + 0.1–2% surfactant", "Dilute aqueous surfactant", "0.1–2% surfactant", ["Wash water"], ["Tap water", "Bubble bath"]),
            ("LAUNDRY_DETERGENT_LIQ", "Liquid Laundry Detergent", "H2O + surfactants + builders", "Formulated surfactant", "20–40% active", ["HE liquid detergent"], ["Dish soap", "Fabric softener"]),
            ("GLASS_CLEANER_AQ", "Ammonia/Alcohol Glass Cleaner", "H2O + IPA/NH3 + surfactant", "Aqueous window cleaner", "2–10% co-solvent", ["Blue glass cleaner"], ["Dilute alcohol", "Tap water"]),
            ("MOUTHWASH_AQ", "Mouthwash (Alcohol / Alcohol-Free)", "H2O + C2H5OH/cetylpyridinium", "Oral rinse solution", "0–27% ABV + solutes", ["Antiseptic rinse"], ["Ethanol 20%", "Saline"]),
            ("SOY_SAUCE", "Soy Sauce", "H2O + 14–18% NaCl + amino acids", "High-salinity fermented sauce", "14–18% w/v salt", ["Brewed shoyu", "Tamari"], ["Medium/saturated NaCl brine", "Balsamic"]),
            ("WORCESTERSHIRE_SAUCE", "Worcestershire Sauce", "H2O + vinegar + molasses + salt", "Fermented condiment", "Mixed acid-salt-sugar", ["Standard condiment"], ["Soy sauce", "Balsamic"]),
            ("HOT_SAUCE_VINEGAR", "Vinegar-Based Hot Sauce", "H2O + vinegar + pepper + NaCl", "Acidic salted suspension", "3–6% salt + acetic", ["Cayenne pepper sauce"], ["Vinegar", "Saline"]),
        ],
    )

    assert len(entries) >= 100, f"Catalog must contain >=100 entries, got {len(entries)}"
    seen = set()
    for e in entries:
        eid = e["entry_id"]
        assert eid not in seen, f"Duplicate entry_id: {eid}"
        seen.add(eid)
    return entries


def export_default_catalog(output_path: Path) -> dict[str, Any]:
    entries = build_100plus_catalog_entries()
    payload = {
        "schema_version": "LSL-1.0.0",
        "catalog_id": "LSL_CATALOG_CORE_108",
        "catalog_version": "1.0.0",
        "entry_count": len(entries),
        "validated_active_count": 0,
        "governing_notice": (
            "All entries are initialized as UNMEASURED_CATALOG_ONLY. "
            "No chemical identity may be returned until Stage 1 verified physical measurements "
            "under a locked AcquisitionConfig promote the entry to VALIDATED_DEPLOYABLE."
        ),
        "entries": entries,
    }
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return payload
