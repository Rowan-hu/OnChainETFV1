// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";

import "../../src/libraries/FullMath.sol";

import "../utils/TestHelper.sol";

contract FullMathTest is TestHelper {
    FullMathWrapper public wrapper;

    function setUp() public {
        wrapper = new FullMathWrapper();
    }

    function test_MulDiv_Simple() public {
        uint256 result = wrapper.mulDiv(10, 5, 2);
        assertEq(result, 25, "10*5/2 should be 25");
    }

    function test_MulDiv_NoOverflow() public {
        uint256 result = wrapper.mulDiv(100, 200, 4);
        assertEq(result, 5000, "100*200/4 should be 5000");
    }

    function test_MulDiv_WithOverflow() public {
        uint256 a = 1 << 200;
        uint256 b = 1 << 200;
        uint256 denominator = 1 << 250;
        uint256 result = wrapper.mulDiv(a, b, denominator);
        assertEq(result, 1 << 150, "handles 512-bit path");
    }

    function test_MulDiv_MaxValues() public {
        uint256 a = type(uint256).max;
        uint256 result = wrapper.mulDiv(a, 1, 1);
        assertEq(result, a, "max * 1 / 1 == max");
    }

    function test_MulDiv_Precision() public {
        uint256 result = wrapper.mulDiv(1e18, 1e18, 3);
        uint256 expected = 333333333333333333333333333333333333;
        assertEq(result, expected, "precision matches solidity div");
    }

    function test_RevertWhen_MulDiv_ZeroDenominator() public {
        vm.expectRevert();
        wrapper.mulDiv(1, 1, 0);
    }

    function test_RevertWhen_MulDiv_DenominatorTooSmall() public {
        vm.expectRevert();
        wrapper.mulDiv(type(uint256).max, type(uint256).max, 1);
    }

    function test_MulDivRoundingUp_Simple() public {
        uint256 result = wrapper.mulDivRoundingUp(10, 5, 2);
        assertEq(result, 25, "no remainder behaves like mulDiv");
    }

    function test_MulDivRoundingUp_WithRemainder() public {
        uint256 result = wrapper.mulDivRoundingUp(10, 5, 3);
        assertEq(result, 17, "rounding up with remainder");
    }

    function test_MulDivRoundingUp_NoRemainder() public {
        uint256 result = wrapper.mulDivRoundingUp(10, 6, 3);
        assertEq(result, 20, "exact division unchanged");
    }

    function test_RevertWhen_MulDivRoundingUp_Overflow() public {
        vm.expectRevert();
        wrapper.mulDivRoundingUp(type(uint256).max, type(uint256).max, type(uint256).max - 1);
    }
}

contract FullMathWrapper {
    using FullMath for uint256;

    function mulDiv(uint256 a, uint256 b, uint256 denominator) external pure returns (uint256 result) {
        return FullMath.mulDiv(a, b, denominator);
    }

    function mulDivRoundingUp(uint256 a, uint256 b, uint256 denominator) external pure returns (uint256 result) {
        return FullMath.mulDivRoundingUp(a, b, denominator);
    }
}
