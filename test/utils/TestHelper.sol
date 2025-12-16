// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "./Constants.sol";
import "../../src/OnChainETFVault.sol";
import "../../src/OnChainETFRouter.sol";
import "../../src/PriceOracle.sol";

contract TestHelper is Test, Constants {
    function assertApproxEq(uint256 a, uint256 b, uint256 tolerance) internal {
        uint256 diff = a > b ? a - b : b - a;
        if (diff > tolerance) {
            emit log("Error: a ~= b not satisfied [uint]");
            emit log_named_uint("   Expected", b);
            emit log_named_uint("     Actual", a);
            emit log_named_uint("  Tolerance", tolerance);
            emit log_named_uint("       Diff", diff);
            fail();
        }
    }

    function assertApproxEq(int256 a, int256 b, uint256 tolerance) internal {
        int256 diff = a > b ? a - b : b - a;
        uint256 absDiff = uint256(diff);
        if (absDiff > tolerance) {
            emit log("Error: a ~= b not satisfied [int]");
            emit log_named_int("   Expected", b);
            emit log_named_int("     Actual", a);
            emit log_named_uint("  Tolerance", tolerance);
            emit log_named_uint("       Diff", absDiff);
            fail();
        }
    }

    function assertPercentageWithin(uint256 actual, uint256 expected, uint256 bps) internal {
        if (expected == 0) {
            assertEq(actual, 0, "Expected is zero but actual is not");
            return;
        }

        uint256 diff = actual > expected ? actual - expected : expected - actual;
        uint256 diffBps = (diff * BPS_DENOMINATOR) / expected;

        if (diffBps > bps) {
            emit log("Error: Value not within percentage range");
            emit log_named_uint("       Actual", actual);
            emit log_named_uint("     Expected", expected);
            emit log_named_uint("Allowed (bps)", bps);
            emit log_named_uint(" Actual (bps)", diffBps);
            fail();
        }
    }

    function assertArrayLength(uint256[] memory arr1, uint256[] memory arr2, string memory message) internal {
        assertEq(arr1.length, arr2.length, message);
    }

    function assertArrayLength(address[] memory arr1, address[] memory arr2, string memory message) internal {
        assertEq(arr1.length, arr2.length, message);
    }

    function skipTime(uint256 duration) internal {
        vm.warp(block.timestamp + duration);
    }

    function skipDays(uint256 days_) internal {
        skipTime(days_ * ONE_DAY);
    }

    function skipWeeks(uint256 numWeeks) internal {
        skipTime(numWeeks * ONE_WEEK);
    }

    function setBlockTimestamp(uint256 timestamp) internal {
        vm.warp(timestamp);
    }

    function createUser(string memory name) internal returns (address) {
        return makeAddr(name);
    }

    function createUsers(uint256 count) internal returns (address[] memory users) {
        users = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            users[i] = makeAddr(string(abi.encodePacked("user", vm.toString(i))));
        }
    }

    function labelAddress(address addr, string memory label) internal {
        vm.label(addr, label);
    }

    function dealETH(address to, uint256 amount) internal {
        vm.deal(to, amount);
    }

    function dealToken(address token, address to, uint256 amount) internal {
        deal(token, to, amount);
    }

    function prankUser(address user) internal {
        vm.prank(user);
    }

    function startPrankUser(address user) internal {
        vm.startPrank(user);
    }

    function stopPrankUser() internal {
        vm.stopPrank();
    }

    function calculatePercentage(uint256 value, uint256 bps) internal pure returns (uint256) {
        return (value * bps) / BPS_DENOMINATOR;
    }

    function calculateDeviationBps(uint256 actual, uint256 expected) internal pure returns (uint256) {
        if (expected == 0) return actual == 0 ? 0 : type(uint256).max;
        uint256 diff = actual > expected ? actual - expected : expected - actual;
        return (diff * BPS_DENOMINATOR) / expected;
    }

    function applySlippage(uint256 amount, uint256 slippageBps) internal pure returns (uint256 minAmount) {
        minAmount = amount - calculatePercentage(amount, slippageBps);
    }

    function scaleAmount(uint256 amount, uint8 fromDecimals, uint8 toDecimals) internal pure returns (uint256) {
        if (fromDecimals == toDecimals) {
            return amount;
        } else if (fromDecimals < toDecimals) {
            return amount * (10 ** (toDecimals - fromDecimals));
        } else {
            return amount / (10 ** (fromDecimals - toDecimals));
        }
    }

    function startRecordingEvents() internal {
        vm.recordLogs();
    }

    function getRecordedEvents() internal returns (Vm.Log[] memory) {
        return vm.getRecordedLogs();
    }

    function expectEmitFrom(address emitter) internal {
        vm.expectEmit(true, true, true, true, emitter);
    }

    uint256 private gasStart;

    function startMeasuringGas() internal {
        gasStart = gasleft();
    }

    function stopMeasuringGas() internal view returns (uint256 gasUsed) {
        gasUsed = gasStart - gasleft();
    }

    function measureAndLogGas(string memory label) internal {
        uint256 gasUsed = stopMeasuringGas();
        emit log_named_uint(string(abi.encodePacked(label, " Gas")), gasUsed);
    }

    uint256 private snapshotId;

    function createSnapshot() internal returns (uint256) {
        snapshotId = vm.snapshot();
        return snapshotId;
    }

    function restoreSnapshot(uint256 id) internal {
        vm.revertTo(id);
    }

    function restoreLastSnapshot() internal {
        require(snapshotId != 0, "No snapshot created");
        vm.revertTo(snapshotId);
    }

    function logSeparator() internal {
        emit log("==================================================");
    }

    function logTestTitle(string memory title) internal {
        logSeparator();
        emit log(title);
        logSeparator();
    }

    function logBalance(address token, address user, string memory label) internal view {
        uint256 balance = IERC20(token).balanceOf(user);
        console.log(label, "balance:", balance);
    }
}

