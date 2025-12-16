// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "../../src/interfaces/IChainlinkAggregator.sol";

contract MockChainlink is AggregatorV3Interface {
    uint8 private _decimals;

    int256 private _answer;

    uint256 private _updatedAt;

    uint80 private _roundId;

    uint80 private _answeredInRound;

    string private _description;

    uint256 private constant VERSION = 1;

    constructor(uint8 decimals_, int256 initialAnswer, string memory description_) {
        _decimals = decimals_;
        _answer = initialAnswer;
        _updatedAt = block.timestamp;
        _roundId = 1;
        _answeredInRound = 1;
        _description = description_;
    }

    function setAnswer(int256 answer) external {
        _answer = answer;
        _updatedAt = block.timestamp;
        _roundId++;
        _answeredInRound = _roundId;
    }

    function setAnswerWithTimestamp(int256 answer, uint256 updatedAt) external {
        _answer = answer;
        _updatedAt = updatedAt;
        _roundId++;
        _answeredInRound = _roundId;
    }

    function setRoundData(int256 answer, uint256 updatedAt, uint80 roundId, uint80 answeredInRound) external {
        _answer = answer;
        _updatedAt = updatedAt;
        _roundId = roundId;
        _answeredInRound = answeredInRound;
    }

    function setStalePrice() external {
        _answeredInRound = _roundId - 1;
    }

    function decimals() external view override returns (uint8) {
        return _decimals;
    }

    function description() external view override returns (string memory) {
        return _description;
    }

    function version() external pure override returns (uint256) {
        return VERSION;
    }

    function getRoundData(uint80)
        external
        view
        override
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        return (_roundId, _answer, _updatedAt, _updatedAt, _answeredInRound);
    }

    function latestRoundData()
        external
        view
        override
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound)
    {
        return (_roundId, _answer, _updatedAt, _updatedAt, _answeredInRound);
    }
}

