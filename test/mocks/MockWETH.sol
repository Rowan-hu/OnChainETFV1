// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "./MockERC20.sol";

contract MockWETH is MockERC20 {
    event Deposit(address indexed dst, uint256 wad);

    event Withdrawal(address indexed src, uint256 wad);

    constructor() MockERC20("Wrapped Ether", "WETH", 18) {}

    function deposit() external payable {
        require(msg.value > 0, "MockWETH: deposit amount is zero");

        _mint(msg.sender, msg.value);

        emit Deposit(msg.sender, msg.value);
    }

    function withdraw(uint256 wad) external {
        require(wad > 0, "MockWETH: withdraw amount is zero");

        require(balanceOf(msg.sender) >= wad, "MockWETH: insufficient balance");

        _burn(msg.sender, wad);

        (bool success,) = msg.sender.call{value: wad}("");
        require(success, "MockWETH: ETH transfer failed");

        emit Withdrawal(msg.sender, wad);
    }

    receive() external payable {
        if (msg.value > 0) {
            _mint(msg.sender, msg.value);
            emit Deposit(msg.sender, msg.value);
        }
    }

    fallback() external payable {
        if (msg.value > 0) {
            _mint(msg.sender, msg.value);
            emit Deposit(msg.sender, msg.value);
        }
    }
}

