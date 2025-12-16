// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "./Bytes.sol";

contract PathEncoder {
    using Bytes for bytes;

    uint256 private constant ADDR_SIZE = 20;

    uint256 private constant FEE_SIZE = 3;

    uint256 private constant MIN_PATH_LENGTH = ADDR_SIZE + FEE_SIZE + ADDR_SIZE;

    uint256 private constant HOP_SIZE = FEE_SIZE + ADDR_SIZE;

    function encodeSingleHop(address tokenIn, uint24 fee, address tokenOut) public pure returns (bytes memory path) {
        path = abi.encodePacked(tokenIn, fee, tokenOut);
    }

    function encodeDoubleHop(address tokenA, uint24 fee1, address tokenB, uint24 fee2, address tokenC)
        public
        pure
        returns (bytes memory path)
    {
        path = abi.encodePacked(tokenA, fee1, tokenB, fee2, tokenC);
    }

    function encodeTripleHop(
        address tokenA,
        uint24 fee1,
        address tokenB,
        uint24 fee2,
        address tokenC,
        uint24 fee3,
        address tokenD
    ) public pure returns (bytes memory path) {
        path = abi.encodePacked(tokenA, fee1, tokenB, fee2, tokenC, fee3, tokenD);
    }

    function encodeMultiHop(address[] memory tokens, uint24[] memory fees) public pure returns (bytes memory path) {
        require(tokens.length >= 2, "At least 2 tokens required");
        require(fees.length == tokens.length - 1, "Invalid fees length");

        path = abi.encodePacked(tokens[0]);

        for (uint256 i = 0; i < fees.length; i++) {
            path = abi.encodePacked(path, fees[i], tokens[i + 1]);
        }
    }

    function encodeSingleHopExactOutput(address tokenOut, uint24 fee, address tokenIn)
        public
        pure
        returns (bytes memory path)
    {
        path = abi.encodePacked(tokenOut, fee, tokenIn);
    }

    function encodeMultiHopExactOutput(address[] memory tokens, uint24[] memory fees)
        public
        pure
        returns (bytes memory path)
    {
        require(tokens.length >= 2, "At least 2 tokens required");
        require(fees.length == tokens.length - 1, "Invalid fees length");

        path = abi.encodePacked(tokens[tokens.length - 1]);

        for (uint256 i = fees.length; i > 0; i--) {
            path = abi.encodePacked(path, fees[i - 1], tokens[i - 1]);
        }
    }

    function reversePathForExactOutput(bytes memory exactInputPath) public pure returns (bytes memory exactOutputPath) {
        require(exactInputPath.length >= MIN_PATH_LENGTH, "Path too short");

        uint256 len = exactInputPath.length;
        exactOutputPath = new bytes(len);

        for (uint256 i = 0; i < len; i++) {
            exactOutputPath[i] = exactInputPath[len - 1 - i];
        }
    }

    function decodeFirstToken(bytes memory path) public pure returns (address tokenA) {
        require(path.length >= MIN_PATH_LENGTH, "Path too short");
        tokenA = path.toAddress(0);
    }

    function decodeLastToken(bytes memory path) public pure returns (address tokenB) {
        require(path.length >= MIN_PATH_LENGTH, "Path too short");
        tokenB = path.toAddress(path.length - ADDR_SIZE);
    }

    function decodeSingleHop(bytes memory path) public pure returns (address tokenA, uint24 fee, address tokenB) {
        require(path.length == MIN_PATH_LENGTH, "Not a single hop path");

        tokenA = path.toAddress(0);
        fee = path.toUint24(ADDR_SIZE);
        tokenB = path.toAddress(ADDR_SIZE + FEE_SIZE);
    }

    function getHopCount(bytes memory path) public pure returns (uint256 hops) {
        require(path.length >= MIN_PATH_LENGTH, "Path too short");
        require((path.length - ADDR_SIZE) % HOP_SIZE == 0, "Invalid path length");

        hops = (path.length - ADDR_SIZE) / HOP_SIZE;
    }

    function isValidPath(bytes memory path) public pure returns (bool valid) {
        if (path.length < MIN_PATH_LENGTH) return false;
        if ((path.length - ADDR_SIZE) % HOP_SIZE != 0) return false;
        return true;
    }

    function validatePathTokens(bytes memory path, address expectedTokenIn, address expectedTokenOut)
        public
        pure
        returns (bool valid)
    {
        if (!isValidPath(path)) return false;

        address actualTokenIn = decodeFirstToken(path);
        address actualTokenOut = decodeLastToken(path);

        return (actualTokenIn == expectedTokenIn && actualTokenOut == expectedTokenOut);
    }

    function isSingleHopPath(bytes memory path) public pure returns (bool) {
        return path.length == MIN_PATH_LENGTH;
    }

    function pathContainsToken(bytes memory path, address token) public pure returns (bool contains) {
        if (!isValidPath(path)) return false;

        uint256 hops = getHopCount(path);

        for (uint256 i = 0; i <= hops; i++) {
            address currentToken = path.toAddress(i * HOP_SIZE);
            if (currentToken == token) {
                return true;
            }
        }

        return false;
    }

    function describePathAsString(bytes memory path) public pure returns (string memory description) {
        if (!isValidPath(path)) {
            return "Invalid path";
        }

        uint256 hops = getHopCount(path);

        if (hops == 1) {
            return "Single-hop path";
        } else if (hops == 2) {
            return "Double-hop path";
        } else if (hops == 3) {
            return "Triple-hop path";
        } else {
            return "Multi-hop path";
        }
    }
}

