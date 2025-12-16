// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract MockERC20 is ERC20 {
    uint8 private _decimals;

    constructor(string memory name_, string memory symbol_, uint8 decimals_) ERC20(name_, symbol_) {
        _decimals = decimals_;
    }

    function mint(address to, uint256 amount) external {
        require(to != address(0), "MockERC20: mint to zero address");

        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external {
        require(from != address(0), "MockERC20: burn from zero address");

        _burn(from, amount);
    }

    function setBalance(address account, uint256 amount) external {
        uint256 currentBalance = balanceOf(account);

        if (amount > currentBalance) {
            _mint(account, amount - currentBalance);
        }else if (amount < currentBalance) {
            _burn(account, currentBalance - amount);
        }
    }

    function decimals() public view virtual override returns (uint8) {
        return _decimals;
    }
}

