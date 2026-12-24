// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test, stdError} from "forge-std/Test.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {PokToken} from "src/PokToken.sol";

contract PokTokenFuzzTest is Test {
    uint256 internal constant TOTAL = 100_000_000 ether;
    uint256 internal constant SECP256K1_N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141;
    uint256 internal constant MAX_RECIPIENTS = 8;
    uint256 internal constant POOL = 4;

    bytes32 internal constant PERMIT_TYPEHASH =
        keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)");

    // ---------------------------------------------------------------- helpers

    /// @dev Random distribution of exactly TOTAL across n positions, with recipients taken from a
    ///      small set (produces duplicates) and amounts that may be 0.
    function _allocation(uint256 n, uint256 seed) internal pure returns (address[] memory r, uint256[] memory a) {
        n = bound(n, 1, MAX_RECIPIENTS);
        r = new address[](n);
        a = new uint256[](n);
        uint256 remaining = TOTAL;
        for (uint256 i; i < n; ++i) {
            uint256 h = uint256(keccak256(abi.encode(seed, i)));
            r[i] = address(uint160(0x1000 + (h % POOL)));
            if (i == n - 1) {
                a[i] = remaining;
            } else {
                // 1 in 4 amounts is exactly 0
                uint256 amt = (h >> 8) % 4 == 0 ? 0 : bound(h >> 16, 0, remaining);
                a[i] = amt;
                remaining -= amt;
            }
        }
    }

    function _deploy() internal returns (PokToken token, address[] memory actors) {
        address[] memory r = new address[](5);
        uint256[] memory a = new uint256[](5);
        actors = new address[](6);
        uint256[5] memory parts =
            [uint256(30_000_000 ether), 25_000_000 ether, 20_000_000 ether, 15_000_000 ether, 10_000_000 ether];
        for (uint256 i; i < 5; ++i) {
            r[i] = makeAddr(string(abi.encodePacked("custodian", vm.toString(i))));
            a[i] = parts[i];
            actors[i] = r[i];
        }
        actors[5] = makeAddr("outsider");
        token = new PokToken(r, a);
    }

    function _digest(PokToken token, address owner_, address spender_, uint256 value, uint256 nonce, uint256 deadline)
        internal
        view
        returns (bytes32)
    {
        bytes32 structHash = keccak256(abi.encode(PERMIT_TYPEHASH, owner_, spender_, value, nonce, deadline));
        return keccak256(abi.encodePacked("\x19\x01", token.DOMAIN_SEPARATOR(), structHash));
    }

    function _sign(PokToken token, uint256 key, address spender_, uint256 value, uint256 nonce, uint256 deadline)
        internal
        view
        returns (uint8 v, bytes32 r, bytes32 s)
    {
        (v, r, s) = vm.sign(key, _digest(token, vm.addr(key), spender_, value, nonce, deadline));
    }

    function _recovered(
        PokToken token,
        address owner_,
        address spender_,
        uint256 value,
        uint256 nonce,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    ) internal view returns (address) {
        return ecrecover(_digest(token, owner_, spender_, value, nonce, deadline), v, r, s);
    }

    // ------------------------------------------------------------ constructor

    function testFuzz_ConstructorAcceptsAnyAllocationSummingToTotal(uint256 n, uint256 seed) public {
        (address[] memory r, uint256[] memory a) = _allocation(n, seed);
        PokToken token = new PokToken(r, a);

        assertEq(token.totalSupply(), TOTAL);
        uint256[POOL] memory expected;
        for (uint256 i; i < r.length; ++i) {
            expected[uint160(r[i]) - 0x1000] += a[i];
        }
        uint256 sum;
        for (uint256 j; j < POOL; ++j) {
            assertEq(token.balanceOf(address(uint160(0x1000 + j))), expected[j]);
            sum += expected[j];
        }
        assertEq(sum, TOTAL);
    }

    function testFuzz_RevertWhen_SumDiffersFromTotal(uint256 n, uint256 seed, uint256 pos, uint256 delta, bool up)
        public
    {
        (address[] memory r, uint256[] memory a) = _allocation(n, seed);
        pos = bound(pos, 0, a.length - 1);
        if (up || a[pos] == 0) {
            a[pos] += bound(delta, 1, 1e30);
        } else {
            a[pos] -= bound(delta, 1, a[pos]);
        }
        vm.expectRevert(PokToken.InvalidSupply.selector);
        new PokToken(r, a);
    }

    function testFuzz_RevertWhen_LengthsDiffer(uint256 n, uint256 m, uint256 seed) public {
        n = bound(n, 0, MAX_RECIPIENTS);
        m = bound(m, 0, MAX_RECIPIENTS);
        if (m == n) m = n == MAX_RECIPIENTS ? n - 1 : n + 1;
        address[] memory r = new address[](n);
        uint256[] memory a = new uint256[](m);
        for (uint256 i; i < n; ++i) {
            r[i] = address(uint160(0x1000 + (uint256(keccak256(abi.encode(seed, i))) % POOL)));
        }
        vm.expectRevert(PokToken.LengthMismatch.selector);
        new PokToken(r, a);
    }

    function testFuzz_RevertWhen_ZeroAddressAtAnyPosition(uint256 n, uint256 seed, uint256 pos) public {
        (address[] memory r, uint256[] memory a) = _allocation(n, seed);
        pos = bound(pos, 0, r.length - 1);
        r[pos] = address(0);
        vm.expectRevert(PokToken.ZeroAddress.selector);
        new PokToken(r, a);
    }

    /// @dev ZeroAddress wins over InvalidSupply even if the sum is wrong.
    function testFuzz_ZeroAddressBeatsInvalidSupply(uint256 n, uint256 seed, uint256 pos) public {
        (address[] memory r, uint256[] memory a) = _allocation(n, seed);
        pos = bound(pos, 0, r.length - 1);
        r[pos] = address(0);
        a[0] += 1;
        vm.expectRevert(PokToken.ZeroAddress.selector);
        new PokToken(r, a);
    }

    /// @dev LengthMismatch wins over ZeroAddress and InvalidSupply.
    function testFuzz_LengthMismatchBeatsZeroAddress(uint256 n, uint256 seed, uint256 pos) public {
        (address[] memory r, uint256[] memory a) = _allocation(n, seed);
        pos = bound(pos, 0, r.length - 1);
        r[pos] = address(0);
        uint256[] memory shorter = new uint256[](a.length - 1);
        vm.expectRevert(PokToken.LengthMismatch.selector);
        new PokToken(r, shorter);
    }

    function testFuzz_RevertWhen_SumOverflows(uint256 first, uint256 second) public {
        first = bound(first, 1, type(uint256).max);
        second = bound(second, type(uint256).max - first + 1, type(uint256).max);
        address[] memory r = new address[](2);
        r[0] = address(0x1000);
        r[1] = address(0x1001);
        uint256[] memory a = new uint256[](2);
        a[0] = first;
        a[1] = second;
        vm.expectRevert(stdError.arithmeticError);
        new PokToken(r, a);
    }

    // --------------------------------------------------------- transfers

    /// @dev Random transfer/transferFrom sequence: supply does not change and balances follow a model.
    function testFuzz_TransferSequenceConservesSupplyAndMatchesModel(uint256[16] memory ops) public {
        (PokToken token, address[] memory actors) = _deploy();
        uint256[] memory model = new uint256[](actors.length);
        for (uint256 i; i < actors.length; ++i) {
            model[i] = token.balanceOf(actors[i]);
        }

        for (uint256 k; k < ops.length; ++k) {
            uint256 h = uint256(keccak256(abi.encode(ops[k], k)));
            uint256 from = h % actors.length;
            uint256 to = (h >> 8) % actors.length;
            uint256 amount = bound(ops[k], 0, model[from]);

            if ((h >> 16) % 2 == 0) {
                vm.prank(actors[from]);
                token.transfer(actors[to], amount);
            } else {
                address spender_ = actors[(h >> 24) % actors.length];
                vm.prank(actors[from]);
                token.approve(spender_, amount);
                vm.prank(spender_);
                token.transferFrom(actors[from], actors[to], amount);
            }
            model[from] -= amount;
            model[to] += amount;

            assertEq(token.totalSupply(), TOTAL);
            uint256 sum;
            for (uint256 i; i < actors.length; ++i) {
                assertEq(token.balanceOf(actors[i]), model[i]);
                sum += token.balanceOf(actors[i]);
            }
            assertEq(sum, TOTAL);
        }
    }

    function testFuzz_RevertWhen_TransferExceedsBalance(uint256 who, uint256 excess) public {
        (PokToken token, address[] memory actors) = _deploy();
        address from = actors[bound(who, 0, actors.length - 1)];
        uint256 bal = token.balanceOf(from);
        uint256 amount = bound(excess, bal + 1, type(uint256).max);

        vm.prank(from);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, from, bal, amount));
        token.transfer(actors[0] == from ? actors[1] : actors[0], amount);

        // the exact limit does pass
        vm.prank(from);
        token.transfer(actors[0] == from ? actors[1] : actors[0], bal);
        assertEq(token.balanceOf(from), 0);
        assertEq(token.totalSupply(), TOTAL);
    }

    function testFuzz_RevertWhen_TransferFromExceedsAllowance(uint256 allowed, uint256 amount) public {
        (PokToken token, address[] memory actors) = _deploy();
        address owner_ = actors[0];
        address spender_ = actors[5];
        allowed = bound(allowed, 0, 30_000_000 ether - 1);
        amount = bound(amount, allowed + 1, 30_000_000 ether);

        vm.prank(owner_);
        token.approve(spender_, allowed);
        vm.prank(spender_);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender_, allowed, amount)
        );
        token.transferFrom(owner_, spender_, amount);
    }

    // ------------------------------------------------------------------ permit

    function testFuzz_PermitValidSetsAllowanceAndBumpsNonce(uint256 key, address spender_, uint256 value, uint256 dl)
        public
    {
        PokToken token;
        (token,) = _deploy();
        spender_ = address(uint160(bound(uint160(spender_), 1, type(uint160).max)));
        key = bound(key, 1, SECP256K1_N - 1);
        address owner_ = vm.addr(key);
        uint256 deadline = bound(dl, block.timestamp, type(uint256).max);
        (uint8 v, bytes32 r, bytes32 s) = _sign(token, key, spender_, value, 0, deadline);

        token.permit(owner_, spender_, value, deadline, v, r, s);

        assertEq(token.allowance(owner_, spender_), value);
        assertEq(token.nonces(owner_), 1);

        // replay: the nonce is already 1, the recovered signer is different
        address rec = _recovered(token, owner_, spender_, value, 1, deadline, v, r, s);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612InvalidSigner.selector, rec, owner_));
        token.permit(owner_, spender_, value, deadline, v, r, s);
        assertEq(token.nonces(owner_), 1);
    }

    function testFuzz_RevertWhen_PermitExpired(uint256 key, uint256 nowTs, uint256 dl, uint256 value) public {
        PokToken token;
        (token,) = _deploy();
        key = bound(key, 1, SECP256K1_N - 1);
        address owner_ = vm.addr(key);
        nowTs = bound(nowTs, 1, type(uint64).max);
        uint256 deadline = bound(dl, 0, nowTs - 1);
        address spender_ = address(0xBEEF);
        (uint8 v, bytes32 r, bytes32 s) = _sign(token, key, spender_, value, 0, deadline);

        vm.warp(nowTs);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612ExpiredSignature.selector, deadline));
        token.permit(owner_, spender_, value, deadline, v, r, s);
        assertEq(token.nonces(owner_), 0);
        assertEq(token.allowance(owner_, spender_), 0);
    }

    function testFuzz_RevertWhen_PermitSignerIsWrong(uint256 key, uint256 otherKey, uint256 value) public {
        PokToken token;
        (token,) = _deploy();
        key = bound(key, 1, SECP256K1_N - 1);
        otherKey = bound(otherKey, 1, SECP256K1_N - 1);
        if (otherKey == key) otherKey = key == 1 ? 2 : key - 1;
        address owner_ = vm.addr(key);
        address spender_ = address(0xBEEF);
        uint256 deadline = block.timestamp + 1 days;
        // the digest is the real owner's, but another key signs it
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(otherKey, _digest(token, owner_, spender_, value, 0, deadline));

        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612InvalidSigner.selector, vm.addr(otherKey), owner_));
        token.permit(owner_, spender_, value, deadline, v, r, s);
        assertEq(token.nonces(owner_), 0);
        assertEq(token.allowance(owner_, spender_), 0);
    }

    /// @dev A signature valid for (spender, value, deadline) does not work with other parameters.
    function testFuzz_RevertWhen_PermitParamsDifferFromSigned(uint256 key, uint256 value, uint256 which) public {
        PokToken token;
        (token,) = _deploy();
        key = bound(key, 1, SECP256K1_N - 1);
        address owner_ = vm.addr(key);
        address spender_ = address(0xBEEF);
        uint256 deadline = block.timestamp + 1 days;
        (uint8 v, bytes32 r, bytes32 s) = _sign(token, key, spender_, value, 0, deadline);

        address badSpender = spender_;
        uint256 badValue = value;
        uint256 badDeadline = deadline;
        which = bound(which, 0, 2);
        if (which == 0) badSpender = address(0xCAFE);
        else if (which == 1) badValue = value == type(uint256).max ? value - 1 : value + 1;
        else badDeadline = deadline + 1;

        address rec = _recovered(token, owner_, badSpender, badValue, 0, badDeadline, v, r, s);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612InvalidSigner.selector, rec, owner_));
        token.permit(owner_, badSpender, badValue, badDeadline, v, r, s);
        assertEq(token.nonces(owner_), 0);
        assertEq(token.allowance(owner_, badSpender), 0);
    }

    function _failedPermit(PokToken token, uint256 key, uint256 value, uint256 nonce, uint256 deadline) internal {
        address owner_ = vm.addr(key);
        address spender_ = address(0xBEEF);
        // signed with the next nonce: with the current nonce it recovers a different signer
        (uint8 v, bytes32 r, bytes32 s) = _sign(token, key, spender_, value, nonce + 1, deadline);
        address rec = _recovered(token, owner_, spender_, value, nonce, deadline, v, r, s);
        vm.expectRevert(abi.encodeWithSelector(ERC20Permit.ERC2612InvalidSigner.selector, rec, owner_));
        token.permit(owner_, spender_, value, deadline, v, r, s);
    }

    function _validPermit(PokToken token, uint256 key, uint256 value, uint256 nonce, uint256 deadline) internal {
        (uint8 v, bytes32 r, bytes32 s) = _sign(token, key, address(0xBEEF), value, nonce, deadline);
        token.permit(vm.addr(key), address(0xBEEF), value, deadline, v, r, s);
    }

    /// @dev The nonce only increases with valid permits; failed ones in between do not touch it.
    function testFuzz_NonceOnlyIncreasesWithValidPermits(uint256 key, uint256[4] memory values) public {
        PokToken token;
        (token,) = _deploy();
        key = bound(key, 1, SECP256K1_N - 1);
        address owner_ = vm.addr(key);
        uint256 deadline = block.timestamp + 1 days;

        for (uint256 i; i < values.length; ++i) {
            _failedPermit(token, key, values[i], i, deadline);
            assertEq(token.nonces(owner_), i);
            _validPermit(token, key, values[i], i, deadline);
            assertEq(token.nonces(owner_), i + 1);
            assertEq(token.allowance(owner_, address(0xBEEF)), values[i]);
        }
    }
}
