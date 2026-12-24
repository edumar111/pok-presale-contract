// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {Deploy} from "script/Deploy.s.sol";
import {HelperConfig} from "script/HelperConfig.s.sol";
import {TestStable} from "src/test-tokens/TestStable.sol";
import {ITestStable} from "src/interfaces/ITestStable.sol";
import {MockAggregator} from "test/mocks/MockAggregator.sol";
import {IPresale} from "src/interfaces/IPresale.sol";
import {IPresaleErrors} from "src/interfaces/IPresaleErrors.sol";

/// @notice Runs `Deploy.deploy` (without a real key) and checks distribution, addresses, TGE and purchases.
contract DeployTest is Test {
    uint256 internal constant START_DELAY = 15 minutes;
    uint256 internal constant PHASE_DURATION = 7 days;
    uint256 internal constant MAX_TGE_DELAY = 30 days;
    uint256 internal constant RESERVE_DELAY = 180 days;
    uint256 internal constant ETH_PRICE = 2_000e8;

    uint256 internal constant TOTAL = 100_000_000 ether;
    uint256 internal constant PRESALE_AMT = 30_000_000 ether;
    uint256 internal constant TREASURY_AMT = 25_000_000 ether;
    uint256 internal constant LIQUIDITY_AMT = 20_000_000 ether;
    uint256 internal constant TEAM_AMT = 15_000_000 ether;
    uint256 internal constant RESERVE_AMT = 10_000_000 ether;

    uint256 internal constant BUY_USD = 100; // USD 100 purchase
    uint256 internal constant TOKENS_FOR_100_USD = 10_000 ether; // at USD 0.010 per token
    uint256 internal constant STABLE_UNIT = 1e6;
    uint256 internal constant ETH_FOR_100_USD = 0.05 ether; // USD 100 with ETH at USD 2,000

    Deploy internal script;
    address internal deployer;
    Deploy.DeployParams internal params;

    function setUp() public {
        vm.chainId(31337);
        deployer = makeAddr("deployer");
        script = new Deploy();
        params = Deploy.DeployParams(START_DELAY, PHASE_DURATION, 0);
    }

    function test_distribution_exactBalances() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);

        assertEq(d.token.balanceOf(address(d.presale)), PRESALE_AMT);
        assertEq(d.token.balanceOf(address(d.treasury)), TREASURY_AMT);
        assertEq(d.token.balanceOf(deployer), LIQUIDITY_AMT);
        assertEq(d.token.balanceOf(address(d.team)), TEAM_AMT);
        assertEq(d.token.balanceOf(address(d.reserve)), RESERVE_AMT);
        assertEq(d.token.totalSupply(), TOTAL);
        assertEq(d.token.balanceOf(deployer) + d.token.balanceOf(address(d.presale)), LIQUIDITY_AMT + PRESALE_AMT);
    }

    function test_token_atPredictedAddress() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(address(d.token), d.predictedToken);
        assertEq(d.presale.saleTokenAddress(), address(d.token));
    }

    function test_roles_deployerIsOwnerAndBeneficiary() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.presale.owner(), deployer);
        assertEq(d.presale.fundsReceiverAddress(), deployer);
        assertEq(d.team.owner(), deployer);
        assertEq(d.treasury.owner(), deployer);
        assertEq(d.reserve.owner(), deployer);
    }

    function test_presaleParams_matchTokenomics() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.presale.maxSellingAmount(), PRESALE_AMT);
        assertEq(d.presale.minBuyUsd(), 10e18);
        assertEq(d.presale.maxPerWalletUsd(), 5_000e18);
        assertEq(d.presale.startingTime(), block.timestamp + START_DELAY);
        assertEq(d.presale.endingTime(), d.startingTime + 3 * PHASE_DURATION);
        uint256[3] memory prices = [uint256(10_000), 15_000, 20_000];
        for (uint256 i; i < 3; ++i) {
            (uint256 cap, uint256 price, uint256 endTime, uint256 sold) = d.presale.phases(i);
            assertEq(cap, 10_000_000 ether);
            assertEq(price, prices[i]);
            assertEq(endTime, d.startingTime + (i + 1) * PHASE_DURATION);
            assertEq(sold, 0);
        }
    }

    function test_tge_alignedAndSetOnlyOnce() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.tge, d.endingTime);
        assertEq(d.presale.claimStart(), d.tge);
        assertEq(d.team.start(), d.tge);
        assertEq(d.treasury.start(), d.tge);
        assertEq(d.reserve.start(), d.tge + RESERVE_DELAY);

        vm.prank(deployer);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimStartAlreadySet.selector, d.tge));
        d.presale.setClaimStart(d.tge);
    }

    function test_tge_withDelayStillAligned() public {
        params.tgeDelay = MAX_TGE_DELAY;
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.tge, d.endingTime + MAX_TGE_DELAY);
        assertEq(d.presale.claimStart(), d.tge);
        assertEq(d.team.start(), d.tge);
        assertEq(d.treasury.start(), d.tge);
        assertEq(d.reserve.start(), d.tge + RESERVE_DELAY);
    }

    function test_deploy_revertsWhenTgeDelayAboveLimit() public {
        params.tgeDelay = MAX_TGE_DELAY + 1;
        uint256 ending = block.timestamp + START_DELAY + 3 * PHASE_DURATION;
        vm.expectRevert(
            abi.encodeWithSelector(
                Deploy.TgeOutOfRange.selector, ending + MAX_TGE_DELAY + 1, ending, ending + MAX_TGE_DELAY
            )
        );
        script.deploy(deployer, params);
    }

    function test_phaseDuration_isConfigurable() public {
        params.phaseDuration = 1 hours;
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.endingTime, d.startingTime + 3 * 3600);
        (,, uint256 end1,) = d.presale.phases(0);
        assertEq(end1, d.startingTime + 1 hours);
    }

    function test_buyWithStable_afterStart() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        vm.warp(d.startingTime);
        address buyer = makeAddr("buyer");
        uint256 amount = BUY_USD * STABLE_UNIT;
        vm.prank(buyer);
        TestStable(d.usdt).faucet();

        IPresale.Quote memory q = d.presale.quoteStable(d.usdt, amount);
        assertEq(uint256(q.status), uint256(IPresale.QuoteStatus.Ok));
        assertEq(q.tokens, TOKENS_FOR_100_USD);

        vm.startPrank(buyer);
        TestStable(d.usdt).approve(address(d.presale), amount);
        d.presale.buyWithStable(d.usdt, amount, q.tokens);
        vm.stopPrank();

        assertEq(d.presale.userInfo(buyer).purchased, TOKENS_FOR_100_USD);
        assertEq(d.presale.totalSold(), TOKENS_FOR_100_USD);
        assertEq(TestStable(d.usdt).balanceOf(deployer), amount);
    }

    function test_buyWithEther_afterStart() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        vm.warp(d.startingTime);
        MockAggregator(d.ethUsdFeed).set(int256(ETH_PRICE), block.timestamp);
        address buyer = makeAddr("buyer");
        vm.deal(buyer, ETH_FOR_100_USD);
        uint256 receiverBefore = deployer.balance;

        IPresale.Quote memory q = d.presale.quoteEther(ETH_FOR_100_USD);
        assertEq(uint256(q.status), uint256(IPresale.QuoteStatus.Ok));
        assertEq(q.tokens, TOKENS_FOR_100_USD);

        vm.prank(buyer);
        d.presale.buyWithEther{value: ETH_FOR_100_USD}(q.tokens);

        assertEq(d.presale.userInfo(buyer).purchased, TOKENS_FOR_100_USD);
        assertEq(deployer.balance - receiverBefore, ETH_FOR_100_USD);
        assertEq(address(d.presale).balance, 0);
    }

    function test_reserve_locksUntil180DaysAfterTge() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        uint64 unlock = uint64(d.tge + RESERVE_DELAY);
        address token = address(d.token);

        vm.warp(unlock - 1);
        assertEq(d.reserve.releasable(token), 0);
        vm.warp(unlock);
        assertEq(d.reserve.releasable(token), RESERVE_AMT);
    }

    function test_getConfig_anvilDeploysTestStablesAndFeedMock() public {
        HelperConfig.NetworkConfig memory c = new HelperConfig().getConfig(deployer);
        assertEq(TestStable(c.usdt).decimals(), 6);
        assertEq(TestStable(c.usdc).decimals(), 6);
        assertEq(TestStable(c.usdt).symbol(), "tUSDT");
        assertEq(TestStable(c.usdc).symbol(), "tUSDC");
        assertEq(MockAggregator(c.ethUsdFeed).price(), int256(ETH_PRICE));
    }

    function test_deploy_revertsOnUnsupportedChain() public {
        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(HelperConfig.UnsupportedChain.selector, 1));
        script.deploy(deployer, params);
    }

    function test_deploy_sepoliaDeploysTestStables() public {
        vm.chainId(11155111);
        Deploy.Deployment memory d = script.deploy(deployer, params);

        assertEq(TestStable(d.usdt).decimals(), 6);
        assertEq(TestStable(d.usdc).decimals(), 6);
        assertEq(TestStable(d.usdt).name(), "POK Demo Test USDT");
        assertEq(TestStable(d.usdt).symbol(), "tUSDT");
        assertEq(TestStable(d.usdc).name(), "POK Demo Test USDC");
        assertEq(TestStable(d.usdc).symbol(), "tUSDC");
        assertTrue(d.usdt != d.usdc);
        assertEq(d.ethUsdFeed, new HelperConfig().SEPOLIA_ETH_USD_FEED());
        assertEq(address(d.token), d.predictedToken);
        assertEq(d.presale.usdtAddress(), d.usdt);
        assertEq(d.presale.usdcAddress(), d.usdc);
    }

    function test_deploy_sepoliaStableBuyWithFaucetBothTokens() public {
        vm.chainId(11155111);
        Deploy.Deployment memory d = script.deploy(deployer, params);
        vm.warp(d.startingTime);
        address buyer = makeAddr("buyer");
        uint256 amount = BUY_USD * STABLE_UNIT;

        _buyWithFaucet(d, buyer, d.usdt, amount);
        _buyWithFaucet(d, buyer, d.usdc, amount);

        assertEq(d.presale.userInfo(buyer).purchased, 2 * TOKENS_FOR_100_USD);
        assertEq(TestStable(d.usdt).balanceOf(deployer), amount);
        assertEq(TestStable(d.usdc).balanceOf(deployer), amount);
    }

    function test_deployedStables_faucetCapPerPeriodAndIndependentTokens() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        address user = makeAddr("faucetUser");
        uint256 t0 = block.timestamp;
        TestStable usdt = TestStable(d.usdt);
        TestStable usdc = TestStable(d.usdc);

        uint256 amount = usdt.FAUCET_AMOUNT();
        uint256 cooldown = usdt.FAUCET_COOLDOWN();
        vm.startPrank(user);
        usdt.faucet();
        vm.expectRevert(abi.encodeWithSelector(ITestStable.FaucetCooldownActive.selector, user, t0 + cooldown));
        usdt.faucet();
        // the cooldown is per token: the other stable is still available
        usdc.faucet();
        vm.stopPrank();
        assertEq(usdt.balanceOf(user), amount);
        assertEq(usdc.balanceOf(user), amount);

        vm.warp(t0 + cooldown);
        vm.prank(user);
        usdt.faucet();
        assertEq(usdt.balanceOf(user), 2 * amount);
    }

    function test_deployedStables_buyWithWholeFaucetThenCannotRepeat() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        vm.warp(d.startingTime);
        address buyer = makeAddr("buyer");
        TestStable usdc = TestStable(d.usdc);
        uint256 amount = usdc.FAUCET_AMOUNT();
        vm.startPrank(buyer);
        usdc.faucet();
        usdc.approve(address(d.presale), amount);
        d.presale.buyWithStable(d.usdc, amount, 0);
        // used up the whole faucet: cannot repeat until the cooldown is over
        vm.expectRevert(
            abi.encodeWithSelector(
                ITestStable.FaucetCooldownActive.selector, buyer, d.startingTime + usdc.FAUCET_COOLDOWN()
            )
        );
        usdc.faucet();
        vm.stopPrank();
        assertEq(usdc.balanceOf(buyer), 0);
        assertGt(d.presale.userInfo(buyer).purchased, 0);
    }

    function _buyWithFaucet(Deploy.Deployment memory d, address buyer, address stable, uint256 amount) private {
        vm.startPrank(buyer);
        TestStable(stable).faucet();
        TestStable(stable).approve(address(d.presale), amount);
        d.presale.buyWithStable(stable, amount, 0);
        vm.stopPrank();
    }

    /// @dev A single sequential test sets the environment variables (the environment is global to the process): no
    ///      other test reads them. It ends leaving the environment empty.
    function test_run_envDrivenAndMissingDeployer() public {
        // Without a key: the deployer is msg.sender, here forge's default sender.
        vm.setEnv("PRIVATE_KEY", "");
        vm.prank(DEFAULT_SENDER);
        vm.expectRevert(Deploy.MissingDeployer.selector);
        script.run();

        // With a test key derived here and times from the environment.
        (address expected, uint256 pk) = makeAddrAndKey("run-deployer");
        vm.setEnv("PRIVATE_KEY", vm.toString(bytes32(pk)));
        vm.setEnv("START_DELAY", "3600");
        vm.setEnv("PHASE_DURATION", "3600");
        vm.setEnv("TGE_DELAY", "86400");
        Deploy.Deployment memory d = script.run();

        assertEq(d.deployer, expected);
        assertEq(d.startingTime, block.timestamp + 3600);
        assertEq(d.endingTime, d.startingTime + 3 * 3600);
        assertEq(d.tge, d.endingTime + 1 days);
        assertEq(d.presale.owner(), expected);
        assertEq(d.token.balanceOf(address(d.presale)), PRESALE_AMT);
        assertEq(d.token.balanceOf(expected), LIQUIDITY_AMT);
        assertEq(d.token.totalSupply(), TOTAL);

        vm.setEnv("PRIVATE_KEY", "");
        vm.setEnv("START_DELAY", "");
        vm.setEnv("PHASE_DURATION", "");
        vm.setEnv("TGE_DELAY", "");
    }

    function test_deploy_revertsWhenStartDelayBelowMinimumOffAnvil() public {
        params.startDelay = START_DELAY - 1;
        vm.chainId(11155111);
        vm.expectRevert(abi.encodeWithSelector(Deploy.StartDelayTooShort.selector, START_DELAY - 1, START_DELAY));
        script.deploy(deployer, params);

        vm.chainId(1);
        vm.expectRevert(abi.encodeWithSelector(Deploy.StartDelayTooShort.selector, START_DELAY - 1, START_DELAY));
        script.deploy(deployer, params);
    }

    function test_deploy_startDelayAtMinimumPassesValidationOffAnvil() public {
        // Exactly the minimum passes validation and deploys with the Sepolia configuration.
        vm.chainId(11155111);
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(address(d.token), d.predictedToken);
    }

    // ---------------------------------------------------------------- TGE limits

    function test_tge_justBelowLimitPasses() public {
        params.tgeDelay = MAX_TGE_DELAY - 1;
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.presale.claimStart(), d.endingTime + MAX_TGE_DELAY - 1);
    }

    function test_startDelay_zeroStartsNow() public {
        params.startDelay = 0;
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.startingTime, block.timestamp);
        assertEq(d.presale.startingTime(), block.timestamp);
    }

    // ---------------------------------------------------------------- parameters and permissions

    function test_vestingDurations_matchTokenomics() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.treasury.duration(), 730 days);
        assertEq(d.reserve.duration(), 0);
        assertEq(d.team.duration(), 1_095 days);
    }

    function test_noStrayBalances() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        assertEq(d.token.balanceOf(address(script)), 0);
        assertEq(d.token.balanceOf(address(d.token)), 0);
        assertEq(address(d.presale).balance, 0);
        assertEq(TestStable(d.usdt).balanceOf(address(d.presale)), 0);
        assertEq(TestStable(d.usdc).balanceOf(address(d.presale)), 0);
    }

    // ---------------------------------------------------------------- end to end

    function test_e2e_buyThenTgeClaimThenFullVesting() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        vm.warp(d.startingTime);
        address buyer = makeAddr("buyer");
        uint256 amount = BUY_USD * STABLE_UNIT;
        vm.prank(buyer);
        TestStable(d.usdt).faucet();
        vm.startPrank(buyer);
        TestStable(d.usdt).approve(address(d.presale), amount);
        d.presale.buyWithStable(d.usdt, amount, TOKENS_FOR_100_USD);
        vm.stopPrank();

        // Before the TGE nothing is claimed.
        vm.warp(d.tge - 1);
        vm.prank(buyer);
        vm.expectRevert(abi.encodeWithSelector(IPresaleErrors.ClaimNotStarted.selector, d.tge));
        d.presale.claim();

        // TGE: 20%.
        vm.warp(d.tge);
        vm.prank(buyer);
        d.presale.claim();
        assertEq(d.token.balanceOf(buyer), TOKENS_FOR_100_USD * 20 / 100);

        // Halfway through vesting: never more than purchased, always monotonic.
        vm.warp(d.tge + 45 days);
        vm.prank(buyer);
        d.presale.claim();
        uint256 half = d.token.balanceOf(buyer);
        assertGt(half, TOKENS_FOR_100_USD * 20 / 100);
        assertLt(half, TOKENS_FOR_100_USD);
        assertEq(half, TOKENS_FOR_100_USD * 60 / 100);

        // 90 days: exactly what was purchased.
        vm.warp(d.tge + 90 days);
        vm.prank(buyer);
        d.presale.claim();
        assertEq(d.token.balanceOf(buyer), TOKENS_FOR_100_USD);
        assertEq(d.presale.claimed(buyer), TOKENS_FOR_100_USD);
        assertEq(d.presale.totalClaimed(), TOKENS_FOR_100_USD);
    }

    /// @dev With 3 phases of 30 days and `TGE_DELAY = 0`, everything bought (in the first and in the last
    ///      phase) is vested 180 days after the sale starts, and not one second earlier. The custodian
    ///      schedules do not change.
    function test_e2e_allPurchasesReleased180DaysAfterSaleStart() public {
        params.phaseDuration = 30 days;
        Deploy.Deployment memory d = script.deploy(deployer, params);
        address buyer = makeAddr("buyer");
        uint256 amount = BUY_USD * STABLE_UNIT;

        vm.warp(d.startingTime);
        _buyWithFaucet(d, buyer, d.usdt, amount); // phase 1: 10,000 POK
        vm.warp(d.startingTime + 60 days);
        _buyWithFaucet(d, buyer, d.usdc, amount); // phase 3, at USD 0.020: 5,000 POK
        uint256 bought = 15_000 ether;
        assertEq(d.presale.purchased(buyer), bought);
        assertEq(d.tge, d.startingTime + 90 days);

        vm.warp(d.startingTime + 180 days - 1);
        assertLt(d.presale.claimable(buyer), bought);
        vm.warp(d.startingTime + 180 days);
        assertEq(d.presale.claimable(buyer), bought);
        vm.prank(buyer);
        d.presale.claim();
        assertEq(d.token.balanceOf(buyer), bought);

        assertEq(d.team.start(), d.tge);
        assertEq(d.team.cliff(), d.tge + 365 days);
        assertEq(d.team.duration(), 1_095 days);
        assertEq(d.treasury.start(), d.tge);
        assertEq(d.treasury.duration(), 730 days);
        assertEq(d.reserve.start(), d.tge + 180 days);
        assertEq(d.reserve.duration(), 0);
    }

    function test_e2e_reserveReleasesToNewOwnerAfterTransfer() public {
        Deploy.Deployment memory d = script.deploy(deployer, params);
        address other = makeAddr("other");
        vm.prank(deployer);
        d.reserve.transferOwnership(other);

        vm.warp(d.tge + RESERVE_DELAY);
        d.reserve.release(address(d.token));
        assertEq(d.token.balanceOf(other), RESERVE_AMT);
        assertEq(d.token.balanceOf(deployer), LIQUIDITY_AMT);
        assertEq(d.token.balanceOf(address(d.reserve)), 0);
    }
}
