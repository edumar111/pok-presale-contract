// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, stdError} from "forge-std/Test.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {PokToken} from "src/PokToken.sol";

contract PokTokenTest is Test {
    uint256 internal constant PRESALE_AMOUNT = 30_000_000 ether;
    uint256 internal constant TREASURY_AMOUNT = 25_000_000 ether;
    uint256 internal constant LIQUIDITY_AMOUNT = 20_000_000 ether;
    uint256 internal constant TEAM_AMOUNT = 15_000_000 ether;
    uint256 internal constant RESERVE_AMOUNT = 10_000_000 ether;

    bytes32 internal constant PERMIT_TYPEHASH =
        keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");

    address internal presale = makeAddr("presale");
    address internal treasury = makeAddr("treasury");
    address internal liquidity = makeAddr("liquidity");
    address internal team = makeAddr("team");
    address internal reserve = makeAddr("reserve");
    address internal spender = makeAddr("spender");

    PokToken internal token;

    function setUp() public {
        (address[] memory recipients, uint256[] memory amounts) = _validAllocation();
        token = new PokToken(recipients, amounts);
    }

    // ---------------------------------------------------------------- helpers

    function _validAllocation() internal view returns (address[] memory recipients, uint256[] memory amounts) {
        recipients = new address[](5);
        recipients[0] = presale;
        recipients[1] = treasury;
        recipients[2] = liquidity;
        recipients[3] = team;
        recipients[4] = reserve;
        amounts = new uint256[](5);
        amounts[0] = PRESALE_AMOUNT;
        amounts[1] = TREASURY_AMOUNT;
        amounts[2] = LIQUIDITY_AMOUNT;
        amounts[3] = TEAM_AMOUNT;
        amounts[4] = RESERVE_AMOUNT;
    }

    function _sign(uint256 key, address owner_, address spender_, uint256 value, uint256 nonce, uint256 deadline)
        internal
        view
        returns (uint8 v, bytes32 r, bytes32 s)
    {
        bytes32 structHash = keccak256(abi.encode(PERMIT_TYPEHASH, owner_, spender_, value, nonce, deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        (v, r, s) = vm.sign(key, digest);
    }

    // ---------------------------------------------------------- happy path

    function test_ConstructorMintsAllocationToCustodians() public view {
        assertEq(token.totalSupply(), token.TOTAL_SUPPLY());
        assertEq(token.TOTAL_SUPPLY(), 100_000_000 ether);
        assertEq(token.decimals(), 18);
        assertEq(token.name(), "POK");
        assertEq(token.symbol(), "POK");
        assertEq(token.balanceOf(presale), PRESALE_AMOUNT);
        assertEq(token.balanceOf(treasury), TREASURY_AMOUNT);
        assertEq(token.balanceOf(liquidity), LIQUIDITY_AMOUNT);
        assertEq(token.balanceOf(team), TEAM_AMOUNT);
        assertEq(token.balanceOf(reserve), RESERVE_AMOUNT);
        assertEq(token.balanceOf(address(this)), 0);
    }

    function test_ConstructorEmitsTransferForEachMint() public {
        (address[] memory recipients, uint256[] memory amounts) = _validAllocation();
        for (uint256 i; i < recipients.length; ++i) {
            vm.expectEmit(true, true, false, true);
            emit IERC20.Transfer(address(0), recipients[i], amounts[i]);
        }
        new PokToken(recipients, amounts);
    }

    // ----------------------------------------------------- constructor reverts

    function test_RevertWhen_LengthMismatch() public {
        (address[] memory recipients,) = _validAllocation();
        uint256[] memory amounts = new uint256[](4);
        vm.expectRevert(PokToken.LengthMismatch.selector);
        new PokToken(recipients, amounts);
    }

    function test_RevertWhen_RecipientIsZeroAddress() public {
        (address[] memory recipients, uint256[] memory amounts) = _validAllocation();
        recipients[2] = address(0);
        vm.expectRevert(PokToken.ZeroAddress.selector);
        new PokToken(recipients, amounts);
    }

    function test_RevertWhen_ZeroAddressTakesPrecedenceOverInvalidSupply() public {
        (address[] memory recipients, uint256[] memory amounts) = _validAllocation();
        recipients[0] = address(0);
        amounts[4] = RESERVE_AMOUNT - 1;
        vm.expectRevert(PokToken.ZeroAddress.selector);
        new PokToken(recipients, amounts);
    }

    function test_RevertWhen_LengthMismatchTakesPrecedenceOverZeroAddress() public {
        (address[] memory recipients,) = _validAllocation();
        recipients[0] = address(0);
        uint256[] memory amounts = new uint256[](6);
        vm.expectRevert(PokToken.LengthMismatch.selector);
        new PokToken(recipients, amounts);
    }

    function test_RevertWhen_SupplyOneWeiBelowTotal() public {
        (address[] memory recipients, uint256[] memory amounts) = _validAllocation();
        amounts[4] = RESERVE_AMOUNT - 1;
        vm.expectRevert(PokToken.InvalidSupply.selector);
        new PokToken(recipients, amounts);
    }

    function test_RevertWhen_SupplyOneWeiAboveTotal() public {
        (address[] memory recipients, uint256[] memory amounts) = _validAllocation();
        amounts[4] = RESERVE_AMOUNT + 1;
        vm.expectRevert(PokToken.InvalidSupply.selector);
        new PokToken(recipients, amounts);
    }

    function test_RevertWhen_ArraysAreEmpty() public {
        vm.expectRevert(PokToken.InvalidSupply.selector);
        new PokToken(new address[](0), new uint256[](0));
    }

    function test_RevertWhen_SupplyOverflows() public {
        address[] memory recipients = new address[](2);
        recipients[0] = presale;
        recipients[1] = treasury;
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = type(uint256).max;
        amounts[1] = 1;
        vm.expectRevert(stdError.arithmeticError);
        new PokToken(recipients, amounts);
    }

    // --------------------------------------------------------- surface

    function test_NoPrivilegedSurface() public {
        bytes[4] memory calls = [
            abi.encodeWithSignature("mint(address,uint256)", address(this), 1 ether),
            abi.encodeWithSignature("burn(uint256)", 1 ether),
            abi.encodeWithSignature("owner()"),
            abi.encodeWithSignature("pause()")
        ];
        for (uint256 i; i < calls.length; ++i) {
            (bool ok,) = address(token).call(calls[i]);
            assertFalse(ok);
        }
    }

    // ------------------------------------------------------------------ permit

    function test_PermitSetsAllowanceAndBumpsNonce() public {
        (address owner_, uint256 key) = makeAddrAndKey("owner");
        uint256 value = 123 ether;
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(key, owner_, spender, value, 0, deadline);

        vm.expectEmit(true, true, false, true);
        emit IERC20.Approval(owner_, spender, value);
        token.permit(owner_, spender, value, deadline, v, r, s);

        assertEq(token.allowance(owner_, spender), value);
        assertEq(token.nonces(owner_), 1);
    }

    function test_PermitAcceptsDeadlineEqualToTimestamp() public {
        (address owner_, uint256 key) = makeAddrAndKey("owner");
        uint256 deadline = block.timestamp;
        (uint8 v, bytes32 r, bytes32 s) = _sign(key, owner_, spender, 1 ether, 0, deadline);
        token.permit(owner_, spender, 1 ether, deadline, v, r, s);
        assertEq(token.allowance(owner_, spender), 1 ether);
    }

    function test_RevertWhen_PermitExpired() public {
        (address owner_, uint256 key) = makeAddrAndKey("owner");
        // `vm.getBlockTimestamp()`: with `via_ir` the compiler may reuse `block.timestamp` after `vm.warp`
        uint256 deadline = vm.getBlockTimestamp();
        (uint8 v, bytes32 r, bytes32 s) = _sign(key, owner_, spender, 1 ether, 0, deadline);
        vm.warp(deadline + 1);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612ExpiredSignature.selector, deadline));
        token.permit(owner_, spender, 1 ether, deadline, v, r, s);
    }

    function test_RevertWhen_PermitSignerIsWrong() public {
        address owner_ = makeAddr("owner");
        (address other, uint256 otherKey) = makeAddrAndKey("other");
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(otherKey, owner_, spender, 1 ether, 0, deadline);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612InvalidSigner.selector, other, owner_));
        token.permit(owner_, spender, 1 ether, deadline, v, r, s);
    }

    function test_RevertWhen_PermitIsReplayed() public {
        (address owner_, uint256 key) = makeAddrAndKey("owner");
        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(key, owner_, spender, 1 ether, 0, deadline);
        token.permit(owner_, spender, 1 ether, deadline, v, r, s);

        // with nonce 1 the same signature recovers a different signer: require the error with its exact arguments
        bytes32 structHash = keccak256(abi.encode(PERMIT_TYPEHASH, owner_, spender, 1 ether, uint256(1), deadline));
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
        address recovered = ecrecover(digest, v, r, s);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612InvalidSigner.selector, recovered, owner_));
        token.permit(owner_, spender, 1 ether, deadline, v, r, s);
        assertEq(token.nonces(owner_), 1);
    }
}
