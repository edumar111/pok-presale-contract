Summary
 - [incorrect-equality](#incorrect-equality) (2 results) (Medium)
 - [uninitialized-local](#uninitialized-local) (4 results) (Medium)
 - [unused-return](#unused-return) (1 results) (Medium)
 - [timestamp](#timestamp) (10 results) (Low)
 - [low-level-calls](#low-level-calls) (1 results) (Informational)
 - [naming-convention](#naming-convention) (7 results) (Informational)
## incorrect-equality
Impact: Medium
Confidence: High
 - [ ] ID-0
[PresaleAdmin.withdrawUnsold()](../../src/presale/PresaleAdmin.sol#L44-L55) uses a dangerous strict equality:
	- [amount == 0](../../src/presale/PresaleAdmin.sol#L51)

src/presale/PresaleAdmin.sol#L44-L55


 - [ ] ID-1
[PresaleClaim.claim()](../../src/presale/PresaleClaim.sol#L42-L55) uses a dangerous strict equality:
	- [amount == 0](../../src/presale/PresaleClaim.sol#L47)

src/presale/PresaleClaim.sol#L42-L55


## uninitialized-local
Impact: Medium
Confidence: Medium
 - [ ] ID-2
[PokToken.constructor(address[],uint256[]).total](../../src/PokToken.sol#L29) is a local variable never initialized

src/PokToken.sol#L29


 - [ ] ID-3
[PresalePhases.constructor(IPresale.Phase[3],uint256,uint256,uint256).capSum](../../src/presale/PresalePhases.sol#L49) is a local variable never initialized

src/presale/PresalePhases.sol#L49


 - [ ] ID-4
[PresalePricing._stableUsdValue(address,uint256).decimals](../../src/presale/PresalePricing.sol#L28) is a local variable never initialized

src/presale/PresalePricing.sol#L28


 - [ ] ID-5
[PresaleViews.saleStatus().phasesOut](../../src/presale/PresaleViews.sol#L26) is a local variable never initialized

src/presale/PresaleViews.sol#L26


## unused-return
Impact: Medium
Confidence: Medium
 - [ ] ID-6
[PresalePricing.getEtherPrice()](../../src/presale/PresalePricing.sol#L16-L23) ignores return value by [(roundId,price,None,updatedAt,answeredInRound) = IAggregator(dataFeedAddress).latestRoundData()](../../src/presale/PresalePricing.sol#L17-L18)

src/presale/PresalePricing.sol#L16-L23


## timestamp
Impact: Low
Confidence: Medium
 - [ ] ID-7
[PresaleConfig.constructor(address,address,address,address,address,uint256,uint256,uint256,IPresale.BuyLimits)](../../src/presale/PresaleConfig.sol#L62-L102) uses timestamp for comparisons
	Dangerous comparisons:
	- [startingTime_ < block.timestamp](../../src/presale/PresaleConfig.sol#L79)

src/presale/PresaleConfig.sol#L62-L102


 - [ ] ID-8
[PresaleBuy._checkBuyer()](../../src/presale/PresaleBuy.sol#L46-L52) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp < startingTime](../../src/presale/PresaleBuy.sol#L48)
	- [block.timestamp > endingTime](../../src/presale/PresaleBuy.sol#L49)

src/presale/PresaleBuy.sol#L46-L52


 - [ ] ID-9
[PresaleViews._saleBlocker()](../../src/presale/PresaleViews.sol#L65-L71) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp < startingTime](../../src/presale/PresaleViews.sol#L67)
	- [block.timestamp > endingTime](../../src/presale/PresaleViews.sol#L68)

src/presale/PresaleViews.sol#L65-L71


 - [ ] ID-10
[PresaleClaim.claim()](../../src/presale/PresaleClaim.sol#L42-L55) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp < start](../../src/presale/PresaleClaim.sol#L44)
	- [amount == 0](../../src/presale/PresaleClaim.sol#L47)

src/presale/PresaleClaim.sol#L42-L55


 - [ ] ID-11
[PresalePhases._nextOpenPhase(uint256)](../../src/presale/PresalePhases.sol#L96-L104) uses timestamp for comparisons
	Dangerous comparisons:
	- [idx < PRESALE_PHASES_COUNT && (_phases[idx].sold >= _phases[idx].cap || block.timestamp >= _phases[idx].endTime)](../../src/presale/PresalePhases.sol#L99-L100)

src/presale/PresalePhases.sol#L96-L104


 - [ ] ID-12
[PresaleConfig._requireSaleEnded()](../../src/presale/PresaleConfig.sol#L115-L117) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp <= endingTime](../../src/presale/PresaleConfig.sol#L116)

src/presale/PresaleConfig.sol#L115-L117


 - [ ] ID-13
[PresaleClaim._setClaimStart(uint256)](../../src/presale/PresaleClaim.sol#L79-L90) uses timestamp for comparisons
	Dangerous comparisons:
	- [ts_ < earliest](../../src/presale/PresaleClaim.sol#L83)
	- [endingTime > block.timestamp](../../src/presale/PresaleClaim.sol#L82)

src/presale/PresaleClaim.sol#L79-L90


 - [ ] ID-14
[PresaleClaim._claimable(address,uint256)](../../src/presale/PresaleClaim.sol#L100-L104) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp < start_](../../src/presale/PresaleClaim.sol#L101)

src/presale/PresaleClaim.sol#L100-L104


 - [ ] ID-15
[PresalePricing.getEtherPrice()](../../src/presale/PresalePricing.sol#L16-L23) uses timestamp for comparisons
	Dangerous comparisons:
	- [updatedAt == 0 || block.timestamp - updatedAt > MAX_ORACLE_STALENESS](../../src/presale/PresalePricing.sol#L20)

src/presale/PresalePricing.sol#L16-L23


 - [ ] ID-16
[TestStable.faucet()](../../src/test-tokens/TestStable.sol#L29-L37) uses timestamp for comparisons
	Dangerous comparisons:
	- [block.timestamp < next](../../src/test-tokens/TestStable.sol#L31)

src/test-tokens/TestStable.sol#L29-L37


## low-level-calls
Impact: Informational
Confidence: High
 - [ ] ID-17
Low level call in [PresaleBuy.buyWithEther(uint256)](../../src/presale/PresaleBuy.sol#L33-L43):
	- [(success,None) = fundsReceiverAddress.call{value: msg.value}()](../../src/presale/PresaleBuy.sol#L39)

src/presale/PresaleBuy.sol#L33-L43


## naming-convention
Impact: Informational
Confidence: High
 - [ ] ID-18
Function [IPresale.PHASES_COUNT()](../../src/interfaces/IPresale.sol#L222) is not in mixedCase

src/interfaces/IPresale.sol#L222


 - [ ] ID-19
Function [ITestStable.FAUCET_AMOUNT()](../../src/interfaces/ITestStable.sol#L28) is not in mixedCase

src/interfaces/ITestStable.sol#L28


 - [ ] ID-20
Function [IPresale.MAX_ORACLE_STALENESS()](../../src/interfaces/IPresale.sol#L225) is not in mixedCase

src/interfaces/IPresale.sol#L225


 - [ ] ID-21
Function [IPresaleClaim.VESTING_DURATION()](../../src/interfaces/IPresaleClaim.sol#L53) is not in mixedCase

src/interfaces/IPresaleClaim.sol#L53


 - [ ] ID-22
Function [IPresaleClaim.TGE_BPS()](../../src/interfaces/IPresaleClaim.sol#L50) is not in mixedCase

src/interfaces/IPresaleClaim.sol#L50


 - [ ] ID-23
Function [ITestStable.FAUCET_COOLDOWN()](../../src/interfaces/ITestStable.sol#L32) is not in mixedCase

src/interfaces/ITestStable.sol#L32


 - [ ] ID-24
Function [IPresaleClaim.MAX_CLAIM_START_DELAY()](../../src/interfaces/IPresaleClaim.sol#L56) is not in mixedCase

src/interfaces/IPresaleClaim.sol#L56


