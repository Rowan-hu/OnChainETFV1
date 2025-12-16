// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

library Bytes {
    function toAddress(bytes memory data, uint256 index) internal pure returns (address result) {
        require(data.length >= index + 20, "Bytes: toAddress out of bounds");

        assembly {
            result := mload(add(add(data, 0x20), index))

            result := shr(96, result)
        }
    }

    function toUint24(bytes memory data, uint256 index) internal pure returns (uint24 result) {
        require(data.length >= index + 3, "Bytes: toUint24 out of bounds");

        assembly {
            result := mload(add(add(data, 0x20), index))

            result := shr(232, result)
        }
    }

    function toUint256(bytes memory data, uint256 index) internal pure returns (uint256 result) {
        require(data.length >= index + 32, "Bytes: toUint256 out of bounds");

        assembly {
            result := mload(add(add(data, 0x20), index))
        }
    }

    function slice(bytes memory data, uint256 start, uint256 length) internal pure returns (bytes memory result) {
        require(data.length >= start + length, "Bytes: slice out of bounds");

        result = new bytes(length);

        assembly {
            let src := add(add(data, 0x20), start)
            let dst := add(result, 0x20)

            let fullWords := div(length, 32)

            for {
                let i := 0
            } lt(i, fullWords) {
                i := add(i, 1)
            } {
                mstore(add(dst, mul(i, 32)), mload(add(src, mul(i, 32))))
            }

            let remaining := mod(length, 32)
            if remaining {
                let offset := mul(fullWords, 32)
                let srcWord := mload(add(src, offset))
                let mask := sub(shl(mul(8, sub(32, remaining)), 1), 1)
                let dstWord := and(mload(add(dst, offset)), mask)
                let srcMasked := and(srcWord, not(sub(shl(mul(8, sub(32, remaining)), 1), 1)))
                mstore(add(dst, offset), or(srcMasked, dstWord))
            }
        }
    }
}

