/// 12.1.5.70961 active player CREATE and VALUES, owner + party visibility.
/// Declaration order is wire order, including interleaved array elements.
/// All float defaults are explicit because D initializes floats to NaN.
module retail.protocol.fields.v70961;

static import retail.bytes;
import retail.protocol.fields.generator : WireRecord, Bits, ZeroBits, EmptyList, EmptyCString24,
    PackedGuid, SizedName, Collection, CollectionData, Change, Projection;

@Projection(0, 4)
@WireRecord struct ObjectData
{
    @Change(0, 1) int entry;
    @Change(0, 2) uint dynamicFlags;
    @Change(0, 3) float scale = 1;
}

@WireRecord struct ChannelData
{
    int spellID, spellVisualID, scriptVisualID;
    uint startTimeMs, duration;
}

@WireRecord struct Power
{
    int current, maximum;
}

@WireRecord struct PowerRegen
{
    float flat = 0, interrupted = 0;
}

@WireRecord struct VisibleItem
{
    int itemID, secondaryAppearance, conditionalAppearance;
    ushort appearanceMod, visual;
    uint modifiedAppearance;
    ubyte transmogSlot, sheatheCategory;
    Bits!2 transmogAndIllusion;

    // In VALUES each changed equipment slot carries its own nested mask.
    void writeNested(ref retail.bytes.ByteWriter w) const
    {
        import retail.protocol.fields.generator : writeMember;
        w.put!ubyte(0xff);
        w.put!ubyte(cast(ubyte)(0xe0 | (transmogAndIllusion.value << 3)));
        static foreach (i; 0 .. 8) writeMember!i(w, this);
    }
}

@WireRecord struct Stat
{
    int base, positive, negative, support;
}

@WireRecord struct ResistanceMod
{
    int bonus, manaCost;
}

@WireRecord struct Quest
{
    int id;
    ushort stateFlags;
    short[24] objectives;
    long endTime;
    uint objectiveFlags, enabledObjectives;
}

@WireRecord struct ForcedReaction
{
    int faction, reaction;
}

@WireRecord struct ContentOptions
{
    EmptyList conditionalFlags;
    ubyte factionGroup;
    uint expansionMask;
}

@WireRecord struct ScoreSummary
{
    float overall = 0, ladder = 0;
    EmptyList runs;
}

@WireRecord struct Leaver
{
    PackedGuid account;
    float score = 0;
    uint season, leaves, successes;
    int consecutive;
    long lastPenalty, expires;
    int flags;
    Bits!1 isLeaver;
}

@WireRecord struct EmptyItem
{
    int id;
    ZeroBits!7 noMods;
    ZeroBits!1 noBonus;
}

@WireRecord struct Tabard
{
    int emblem, emblemColor, border, borderColor, background;
}

@WireRecord struct NpcAppearance
{
    int unknown, loadout, creature;
    float x = 0, y = 0, z = 0, facing = 0;
    PackedGuid transport;
}

@WireRecord struct Skill
{
    ushort line, step, rank, startingRank, maxRank;
    short tempBonus;
    ushort permBonus;
}

@WireRecord struct Rest
{
    uint threshold;
    ubyte state;
}

@WireRecord struct SchoolMods
{
    int positive, negative;
    float damage = 0, healing = 0;
}

@WireRecord struct WeaponMods
{
    float damage = 0, speed = 0;
}

@WireRecord struct Buyback
{
    uint price;
    long timestamp;
}

@WireRecord struct VendorItem
{
    long availableUntil;
    int item, mount, species, transmogSet, appearance, illusion, toy, price, originalPrice, scene;
    Bits!2 flags;
}

@WireRecord struct DiscordInfo
{
    EmptyCString24 token;
    ulong userID;
    ubyte accountType;
    ulong lobbyID;
    ubyte guildSettings, displayNameType;
}

@WireRecord struct LevelLink
{
    PackedGuid target;
    int level;
}

@WireRecord struct ScoreHistory
{
    EmptyList seasons;
    int runs;
}

@WireRecord struct Outfit
{
    uint id;
    ubyte setType;
    uint icon;
    SizedName!(8, 1) name;
    EmptyList situations, slots;
    uint flags;
}

@WireRecord struct OutfitMetadata
{
    ubyte trigger;
    uint outfitID;
    ubyte mainHand, offHand;
    float cost = 0;
    Bits!1 locked;
}

@WireRecord struct PassiveSpell
{
    int spellID, auraSpellID;
}

@WireRecord struct Customization
{
    uint optionID, choiceID;
}

// Change(parent bit, field bit) uses the update mask, independent of CREATE order.
// For arrays the field bit is the start of the first column of element bits.
/// These fields require owner, empath or extended unit visibility.
struct RestrictedUnitField {}

@Projection(5, 230)
@WireRecord struct UnitData
{
    @Change(0, 6) int displayID;
    @Change(0, 7) uint npcFlags;
    @Change(0, 8) uint npcFlags2;
    @Change(0, 9) uint stateSpellVisualID;
    @Change(0, 10) uint stateAnimID;
    @Change(0, 11) uint stateAnimKitID;
    EmptyList stateWorldEffectIDs;
    @Change(0, 12) uint stateWorldEffectsQuestObjectiveID;
    @Change(0, 13) int spellOverrideNameID;
    @Change(0, 14) PackedGuid charm;
    @Change(0, 15) PackedGuid summon;
    @RestrictedUnitField @Change(0, 16) PackedGuid critter;
    @Change(0, 17) PackedGuid charmedBy;
    @Change(0, 18) PackedGuid summonedBy;
    @Change(0, 19) PackedGuid createdBy;
    @Change(0, 20) PackedGuid demonCreator;
    @Change(0, 21) PackedGuid lookAtControllerTarget;
    @Change(0, 22) PackedGuid target;
    @Change(0, 23) PackedGuid battlePetCompanionGUID;
    @Change(0, 24) ulong battlePetDBID;
    @Change(0, 25) PackedGuid battlePetAttachedToDecorGUID;
    @Change(0, 26) PackedGuid battlePetDecorHouseGUID;
    ChannelData channelData;
    @Change(0, 28) byte spellEmpowerStage;
    @Change(0, 29) uint summonedByHomeRealm;
    @Change(0, 30) ubyte race;
    @Change(0, 31) ubyte classId;
    @Change(32, 33) ubyte playerClassId;
    @Change(32, 34) ubyte sex;
    @Change(32, 35) ubyte creatureType;
    @Change(32, 36) ubyte displayPower;
    @Change(32, 37) uint overrideDisplayPowerID;
    @Change(32, 38) long health;
    @Change(139, 140) Power[10] powers;
    @RestrictedUnitField @Change(139, 160) PowerRegen[10] regen;
    @Change(32, 39) long maxHealth;
    @Change(32, 40) int level;
    @Change(32, 41) int effectiveLevel;
    @Change(32, 42) int contentTuningID;
    @Change(32, 43) int scalingLevelMin;
    @Change(32, 44) int scalingLevelMax;
    @Change(32, 45) int scalingLevelDelta;
    @Change(32, 46) ubyte scalingFactionGroup;
    @Change(32, 47) int factionTemplate;
    VisibleItem[3] virtualItems;
    @Change(32, 48) uint flags;
    @Change(32, 49) uint flags2;
    @Change(32, 50) uint flags3;
    @Change(32, 51) uint flags4;
    @Change(32, 52) uint auraState;
    @Change(184, 185) uint[2] attackRoundBaseTime;
    @RestrictedUnitField @Change(32, 53) uint rangedAttackRoundBaseTime;
    @Change(32, 54) float boundingRadius = 0;
    @Change(32, 55) float combatReach = 0;
    @Change(32, 56) float displayScale = 0;
    @Change(32, 57) int creatureFamily;
    @Change(32, 58) ubyte overrideCreatureType;
    @Change(32, 59) int nativeDisplayID;
    @Change(32, 60) float nativeXDisplayScale = 0;
    @Change(32, 61) int mountDisplayID;
    @Change(32, 62) int cosmeticMountDisplayID;
    @RestrictedUnitField @Change(32, 63) float minDamage = 0;
    @RestrictedUnitField @Change(64, 65) float maxDamage = 0;
    @RestrictedUnitField @Change(64, 66) float minOffHandDamage = 0;
    @RestrictedUnitField @Change(64, 67) float maxOffHandDamage = 0;
    @Change(64, 68) ubyte standState;
    @Change(64, 69) ubyte petTalentPoints;
    @Change(64, 70) ubyte visFlags;
    @Change(64, 71) ubyte animTier;
    @Change(64, 72) uint petNumber;
    @Change(64, 73) uint petNameTimestamp;
    @Change(64, 74) uint petExperience;
    @Change(64, 75) uint petNextLevelExperience;
    @Change(64, 76) float modCastingSpeed = 0;
    @Change(64, 77) float modCastingSpeedNeg = 0;
    @Change(64, 78) float modSpellHaste = 0;
    @Change(64, 79) float modHaste = 0;
    @Change(64, 80) float modRangedHaste = 0;
    @Change(64, 81) float modHasteRegen = 0;
    @Change(64, 82) float modTimeRate = 0;
    @Change(64, 83) int createdBySpell;
    @Change(64, 84) int emoteState;
    @RestrictedUnitField @Change(187, 188) Stat[5] stats;
    @RestrictedUnitField @Change(208, 209) int[7] resistances;
    @RestrictedUnitField @Change(208, 216) ResistanceMod[7] resistanceMods;
    @Change(64, 85) int baseMana;
    @RestrictedUnitField @Change(64, 86) int baseHealth;
    @Change(64, 87) ubyte sheatheState;
    @Change(64, 88) ubyte pvpFlags;
    @Change(64, 89) ubyte petFlags;
    @Change(64, 90) ubyte shapeshiftForm;
    @RestrictedUnitField @Change(64, 91) int attackPower;
    @RestrictedUnitField @Change(64, 92) int attackPowerModPos;
    @RestrictedUnitField @Change(64, 93) int attackPowerModNeg;
    @RestrictedUnitField @Change(64, 94) float attackPowerMultiplier = 0;
    @RestrictedUnitField @Change(64, 95) int attackPowerModSupport;
    @RestrictedUnitField @Change(96, 97) int rangedAttackPower;
    @RestrictedUnitField @Change(96, 98) int rangedAttackPowerModPos;
    @RestrictedUnitField @Change(96, 99) int rangedAttackPowerModNeg;
    @RestrictedUnitField @Change(96, 100) float rangedAttackPowerMultiplier = 0;
    @RestrictedUnitField @Change(96, 101) int rangedAttackPowerModSupport;
    @RestrictedUnitField @Change(96, 102) int mainHandWeaponAttackPower;
    @RestrictedUnitField @Change(96, 103) int offHandWeaponAttackPower;
    @RestrictedUnitField @Change(96, 104) int rangedWeaponAttackPower;
    @RestrictedUnitField @Change(96, 105) int setAttackSpeedAura;
    @RestrictedUnitField @Change(96, 106) float lifesteal = 0;
    @RestrictedUnitField @Change(96, 107) float minRangedDamage = 0;
    @RestrictedUnitField @Change(96, 108) float maxRangedDamage = 0;
    @RestrictedUnitField @Change(96, 109) float manaCostMultiplier = 0;
    @Change(96, 110) float maxHealthModifier = 0;
    @Change(96, 111) float hoverHeight = 0;
    @Change(96, 112) int minItemLevelCutoff;
    @Change(96, 113) int minItemLevel;
    @Change(96, 114) int maxItemLevel;
    @Change(96, 115) int azeriteItemLevel;
    @Change(96, 116) int wildBattlePetLevel;
    @Change(96, 117) int battlePetCompanionExperience;
    @Change(96, 118) uint battlePetCompanionNameTimestamp;
    @Change(96, 119) int interactSpellID;
    @Change(96, 120) int scaleDuration;
    @Change(96, 121) int looksLikeMountID;
    @Change(96, 122) int looksLikeCreatureID;
    @Change(96, 123) int lookAtControllerID;
    @Change(96, 124) int perksVendorItemID;
    @Change(96, 125) int taxiNodesID;
    @Change(96, 126) PackedGuid guildGUID;
    @Change(0, 3) Collection!PassiveSpell passiveSpells;
    @Change(0, 4) Collection!int worldEffects;
    @Change(0, 5) Collection!PackedGuid channelObjects;
    @Change(96, 127) int flightCapabilityID;
    @Change(128, 129) float glideEventSpeedDivisor = 0;
    @Change(128, 130) int driveCapabilityID;
    @Change(128, 131) int maxHealthModifierFlatNeg;
    @Change(128, 132) int maxHealthModifierFlatPos;
    @Change(128, 133) uint silencedSchoolMask;
    @Change(128, 134) uint currentAreaID;
    @Change(128, 135) float nameplateDistanceMod = 0;
    @Change(128, 136) float autoAttackRangeMod = 0;
    @Change(128, 137) PackedGuid nameplateAttachToGUID;
    CollectionData collectionData;
    ZeroBits!2 reservedAndAssistAbsent;
}

@Projection(6, 326)
@WireRecord struct PlayerData
{
    @Change(0, 9) PackedGuid duelArbiter;
    @Change(0, 10) PackedGuid wowAccount;
    @Change(0, 11) PackedGuid bnetAccount;
    @Change(0, 12) ulong guildClubMemberID;
    @Change(0, 13) PackedGuid lootTargetGUID;
    @Change(0, 14) uint playerFlags;
    @Change(0, 15) uint playerFlagsEx;
    @Change(0, 16) uint guildRankID;
    @Change(0, 17) uint guildDeleteDate;
    @Change(0, 18) int guildLevel;
    @Change(0, 3) Collection!Customization customizations;
    @Change(0, 4) Collection!Customization randomCustomizations;
    @Change(50, 51) ubyte[2] partyType;
    @Change(0, 19) ubyte nativeSex;
    @Change(0, 20) ubyte inebriation;
    @Change(0, 21) ubyte pvpTitle;
    @Change(0, 22) ubyte arenaFaction;
    @Change(0, 23) uint duelTeam;
    @Change(0, 24) int guildTimeStamp;
    Quest[175] questLog;
    EmptyList questLogQuestIdToIndex;
    EmptyList questSessionQuestLog;
    @Change(229, 230) VisibleItem[19] visibleItems;
    @Change(0, 26) int playerTitle;
    @Change(0, 27) int fakeInebriation;
    @Change(0, 28) uint virtualPlayerRealm;
    @Change(0, 29) uint currentSpecID;
    @Change(0, 30) int currentCombatTraitConfigSubTreeID;
    @Change(0, 31) int taxiMountAnimKitID;
    @Change(249, 250) float[6] avgItemLevel = 0;
    @Change(32, 33) ubyte currentBattlePetBreedQuality;
    @Change(32, 34) int honorLevel;
    @Change(32, 35) long logoutTime;
    EmptyList arenaCooldowns;
    ForcedReaction[32] forcedReactions;
    @Change(32, 37) int offeredAdvJournalQuestID;
    @Change(32, 38) int offeredScriptQuestID;
    @Change(32, 39) int currentBattlePetSpeciesID;
    EmptyList petNames;
    ContentOptions ctrOptions;
    @Change(32, 41) int covenantID;
    @Change(32, 42) int soulbindID;
    ScoreSummary dungeonScore;
    Leaver leaverInfo;
    @Change(32, 45) PackedGuid spectateTarget;
    @Change(32, 46) int worldLootObjectInventorySwapSlot;
    EmptyItem[16] visibleEquipableSpells;
    @Change(0, 8) Collection!int visualItemReplacements;
    @Change(306, 307) uint[19] plunderstormItemDisplayID;
    Tabard personalTabard;
    NpcAppearance npcAsPlayerInfo;
    CollectionData collectionData;
    SizedName!(6, 3) name;
}

@Projection(7, 398)
@WireRecord struct ActivePlayerData
{
    @Change(163, 164) PackedGuid[105] invSlots;
    @Change(32, 56) PackedGuid farsightObject;
    @Change(32, 57) PackedGuid summonedBattlePetGUID;
    @Change(0, 7) Collection!ulong knownTitles;
    @Change(32, 58) ulong coinage;
    @Change(32, 59) ulong accountBankCoinage;
    @Change(32, 60) int xp;
    @Change(32, 61) int nextLevelXP;
    @Change(32, 62) int trialXP;
    Skill[300] skills;
    @Change(32, 64) int characterPoints;
    @Change(32, 65) int maxTalentTiers;
    @Change(32, 66) uint trackCreatureMask;
    @Change(32, 67) float mainhandExpertise = 0;
    @Change(32, 68) float offhandExpertise = 0;
    @Change(32, 69) float rangedExpertise = 0;
    @Change(70, 71) float combatRatingExpertise = 0;
    @Change(70, 72) float blockPercentage = 0;
    @Change(70, 73) float dodgePercentage = 0;
    @Change(70, 74) float dodgePercentageFromAttribute = 0;
    @Change(70, 75) float parryPercentage = 0;
    @Change(70, 76) float parryPercentageFromAttribute = 0;
    @Change(70, 77) float critPercentage = 0;
    @Change(70, 78) float rangedCritPercentage = 0;
    @Change(70, 79) float offhandCritPercentage = 0;
    @Change(70, 80) float spellCritPercentage = 0;
    @Change(70, 81) int shieldBlock;
    @Change(70, 82) float shieldBlockCritPercentage = 0;
    @Change(70, 83) float mastery = 0;
    @Change(70, 84) float speed = 0;
    @Change(70, 85) float avoidance = 0;
    @Change(70, 86) float sturdiness = 0;
    @Change(70, 87) int versatility;
    @Change(70, 88) float versatilityBonus = 0;
    @Change(70, 89) float pvpPowerDamage = 0;
    @Change(70, 90) float pvpPowerHealing = 0;
    EmptyList[14] bitVectors;
    EmptyList characterDataElements;
    EmptyList accountDataElements;
    Rest[2] restInfo;
    @Change(272, 273) SchoolMods[7] schools;
    @Change(70, 92) int modHealingDonePos;
    @Change(70, 93) float modHealingPercent = 0;
    @Change(70, 94) float modPeriodicHealingDonePercent = 0;
    @Change(301, 302) WeaponMods[3] weapons;
    @Change(70, 95) float modSpellPowerPercent = 0;
    @Change(70, 96) float modResiliencePercent = 0;
    @Change(70, 97) float overrideSpellPowerByAPPercent = 0;
    @Change(70, 98) float overrideAPBySpellPowerPercent = 0;
    @Change(70, 99) int modTargetResistance;
    @Change(70, 100) int modTargetPhysicalResistance;
    @Change(70, 101) uint localFlags;
    @Change(102, 103) ubyte grantableLevels;
    @Change(102, 104) ubyte multiActionBars;
    @Change(102, 105) ubyte lifetimeMaxRank;
    @Change(102, 106) ubyte numRespecs;
    @Change(102, 107) uint pvpMedals;
    @Change(308, 309) Buyback[12] buyback;
    @Change(102, 108) ushort todayHonorableKills;
    @Change(102, 109) ushort yesterdayHonorableKills;
    @Change(102, 110) uint lifetimeHonorableKills;
    @Change(102, 111) int watchedFactionIndex;
    @Change(333, 334) int[32] combatRatings;
    EmptyList pvpInfo;
    @Change(102, 112) int maxLevel;
    @Change(102, 113) int scalingPlayerLevelDelta;
    @Change(102, 114) int maxCreatureScalingLevel;
    @Change(102, 115) ubyte transmogCostMinScalingLevel;
    @Change(366, 367) uint[4] noReagentCostMask;
    @Change(102, 116) int petSpellPower;
    @Change(371, 372) int[2] professionSkillLine;
    @Change(102, 117) float uiHitModifier = 0;
    @Change(102, 118) float uiSpellHitModifier = 0;
    @Change(102, 119) int homeRealmTimeOffset;
    @Change(102, 120) float modPetHaste = 0;
    @Change(102, 121) byte jailersTowerLevelMax;
    @Change(102, 122) byte jailersTowerLevel;
    @Change(102, 123) ubyte localRegenFlags;
    @Change(102, 124) ubyte auraVision;
    @Change(102, 125) ubyte numBackpackSlots;
    @Change(102, 126) int overrideSpellsID;
    @Change(102, 127) ushort lootSpecID;
    @Change(102, 128) uint overrideZonePVPType;
    @Change(374, 375) uint[5] bagSlotFlags;
    @Change(102, 129) int honor;
    @Change(102, 130) int honorNextLevel;
    @Change(102, 131) int perksProgramCurrency;
    @Change(102, 132) ubyte numBankSlots;
    @Change(102, 133) ubyte numCharacterBankTabs;
    @Change(134, 135) ubyte numAccountBankTabs;
    EmptyList researchSites;
    EmptyList researchSiteProgress;
    EmptyList research;
    @Change(0, 11) Collection!int dailyQuestsCompleted;
    @Change(0, 12) Collection!int field_1328;
    @Change(0, 13) Collection!int availableQuestLineXQuestIDs;
    @Change(0, 14) Collection!int heirlooms;
    @Change(0, 15) Collection!uint heirloomFlags;
    @Change(0, 16) Collection!int toys;
    @Change(0, 17) Collection!uint toyFlags;
    @Change(0, 18) Collection!uint transmog;
    @Change(0, 19) Collection!int conditionalTransmog;
    @Change(0, 20) Collection!int selfResSpells;
    @Change(0, 21) Collection!uint runeforgePowers;
    @Change(0, 22) Collection!uint transmogIllusions;
    @Change(0, 23) Collection!uint warbandScenes;
    @Change(0, 24) Collection!uint houseRooms;
    @Change(0, 25) Collection!uint houseExteriorComponents;
    @Change(0, 26) Collection!uint houseThemes;
    @Change(0, 27) Collection!uint houseRoomComponentTextures;
    @Change(0, 28) Collection!uint houseTypes;
    @Change(0, 29) Collection!int unlockedTransmogOutfits;
    EmptyList characterRestrictions;
    EmptyList spellPctModByLabel;
    EmptyList spellFlatModByLabel;
    EmptyList spellPctModPVPByLabel;
    EmptyList spellFlatModPVPByLabel;
    EmptyList researchHistory;
    EmptyList mawPowers;
    EmptyList multiFloorExploration;
    EmptyList recipeProgression;
    VendorItem frozenPerksVendorItem;
    DiscordInfo discordInfo;
    EmptyList replayedQuests;
    EmptyList taskQuests;
    LevelLink levelLinkInfo;
    @Change(32, 41) Collection!int disabledSpells;
    @Change(134, 141) int uiChromieTimeExpansionID;
    @Change(134, 142) int timerunningSeasonID;
    @Change(134, 143) int transportServerTime;
    @Change(134, 144) uint weeklyRewardsPeriodSinceOrigin;
    @Change(134, 145) short debugSoulbindRank;
    ScoreHistory dungeonScore;
    EmptyList traitConfigs;
    @Change(134, 148) uint activeCombatTraitConfigID;
    EmptyList craftingOrders;
    EmptyList personalCraftingOrderCounts;
    EmptyList npcCraftingOrders;
    EmptyList categoryCooldownMods;
    EmptyList weeklySpellUses;
    @Change(380, 381) float[17] itemUpgradeHighWatermark = 0;
    @Change(134, 149) int itemUpgradeHighOnehandWeaponItemID;
    @Change(134, 150) int itemUpgradeHighFingerItemID;
    @Change(134, 151) float itemUpgradeHighFingerWatermark = 0;
    @Change(134, 152) int itemUpgradeHighTrinketItemID;
    @Change(134, 153) float itemUpgradeHighTrinketWatermark = 0;
    @Change(134, 154) ulong lootHistoryInstanceID;
    EmptyList trackedCollectableSources;
    @Change(134, 156) ubyte requiredMountCapabilityFlags;
    EmptyList delveData;
    EmptyList transmogOutfits;
    Outfit viewedOutfit;
    OutfitMetadata transmogMetadata;
    CollectionData collectionData;
    ZeroBits!16 bagFlagsCountsAndOptionals;
}

/// The CGObject fragment when the receiving player is also the subject.
@WireRecord struct SelfFields
{
    ObjectData object;
    UnitData unit;
    PlayerData player;
    ActivePlayerData active;
}

/// Public game object CREATE, without effects or optional assist actions.
@WireRecord struct GameObjectData
{
    int displayID;
    uint spellVisual, stateVisual, stateAnim, stateAnimKit;
    EmptyList stateWorldEffects;
    uint questObjective;
    PackedGuid createdBy, guild;
    uint flags, flagsB;
    float[4] parentRotation = [0f, 0f, 0f, 1f];
    int faction;
    byte state = 1, typeId;
    ubyte percentHealth = 100;
    uint artKit;
    EmptyList doodadSets;
    uint customParam;
    int level;
    uint animGroup, widgetItem, widgetQuality, widgetCount;
    EmptyList worldEffects;
    ZeroBits!1 noAssistAction;
}
