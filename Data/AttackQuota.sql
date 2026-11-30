-- Shared attack spending modifiers. Only assigned by an actual river action.
INSERT INTO Types (Type, Kind) VALUES
('ABILITY_RN_AQ_SPENT_1', 'KIND_ABILITY'),
('ABILITY_RN_AQ_SPENT_2', 'KIND_ABILITY');
INSERT INTO TypeTags (Type, Tag) VALUES
('ABILITY_RN_AQ_SPENT_1', 'CLASS_RANGED'),
('ABILITY_RN_AQ_SPENT_1', 'CLASS_NAVAL_RANGED'),
('ABILITY_RN_AQ_SPENT_2', 'CLASS_RANGED');
INSERT INTO UnitAbilities (UnitAbilityType, Name, Description, Inactive, Permanent) VALUES
('ABILITY_RN_AQ_SPENT_1', 'LOC_RN_AQ_SPENT', 'LOC_RN_AQ_SPENT_DESCRIPTION', 1, 0),
('ABILITY_RN_AQ_SPENT_2', 'LOC_RN_AQ_SPENT', 'LOC_RN_AQ_SPENT_DESCRIPTION', 1, 0);
INSERT INTO Modifiers (ModifierId, ModifierType, Permanent, RunOnce) VALUES
('RN_AQ_UNIT_SPENT_1', 'MODIFIER_UNIT_ADJUST_NUM_ATTACKS', 0, 0),
('RN_AQ_UNIT_SPENT_2', 'MODIFIER_UNIT_ADJUST_NUM_ATTACKS', 0, 0);
INSERT INTO UnitAbilityModifiers (UnitAbilityType, ModifierId) VALUES
('ABILITY_RN_AQ_SPENT_1', 'RN_AQ_UNIT_SPENT_1'),
('ABILITY_RN_AQ_SPENT_2', 'RN_AQ_UNIT_SPENT_2');
INSERT INTO ModifierArguments (ModifierId, Name, Value) VALUES
('RN_AQ_UNIT_SPENT_1', 'Amount', -1),
('RN_AQ_UNIT_SPENT_2', 'Amount', -1);

-- Attach this modifier once per city. Toggle its actual engine
-- requirement by changing the centre plot property, without reattaching it
-- every turn or inventing a DetachModifier method.
INSERT INTO RequirementSets (RequirementSetId, RequirementSetType) VALUES
('RN_AQ_CITY_SPENT', 'REQUIREMENTSET_TEST_ALL');
INSERT INTO Requirements (RequirementId, RequirementType) VALUES
('RN_AQ_CITY_SPENT_PROPERTY', 'REQUIREMENT_PLOT_PROPERTY_MATCHES');
INSERT INTO RequirementSetRequirements (RequirementSetId, RequirementId) VALUES
('RN_AQ_CITY_SPENT', 'RN_AQ_CITY_SPENT_PROPERTY');
INSERT INTO RequirementArguments (RequirementId, Name, Value) VALUES
('RN_AQ_CITY_SPENT_PROPERTY', 'PropertyName', 'RN_AQ_CITY_SPENT'),
('RN_AQ_CITY_SPENT_PROPERTY', 'PropertyMinimum', 1);
INSERT INTO Modifiers (ModifierId, ModifierType, Permanent, RunOnce, SubjectRequirementSetId) VALUES
('RN_AQ_CITY_SPENT_MODIFIER', 'MODIFIER_CITY_ADJUST_ATTACKS_PER_TURN', 0, 0, 'RN_AQ_CITY_SPENT');
INSERT INTO ModifierArguments (ModifierId, Name, Value) VALUES
('RN_AQ_CITY_SPENT_MODIFIER', 'Amount', -1);
