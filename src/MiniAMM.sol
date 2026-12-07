// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @title MiniAMM — a constant-product market maker (Uniswap V2 idea) for ONE pair of tokens
/// @notice x * y = k. Liquidity providers deposit both tokens and receive LP shares (this contract IS the LP token).
///         Traders swap one token for the other and pay a 0.3% fee that stays in the pool.
contract MiniAMM is ERC20, ReentrancyGuard {
    using SafeERC20 for IERC20;

    // ============================================================
    //  PROVIDED PART (identical to the student starter file)
    // ============================================================
    uint256 public constant MINIMUM_LIQUIDITY = 1000;   // shares locked forever at the first deposit
    address public constant DEAD = address(0xdEaD);     // where the locked shares live
    uint256 public constant FEE_NUMERATOR = 997;        // 0.3% fee  ->  trader keeps 997/1000 of the input
    uint256 public constant FEE_DENOMINATOR = 1000;

    IERC20 public immutable tokenA;
    IERC20 public immutable tokenB;
    uint256 public reserveA;    // the pool's INTERNAL accounting of tokenA (not balanceOf!)
    uint256 public reserveB;

    event LiquidityAdded(address indexed provider, uint256 amountA, uint256 amountB, uint256 shares);
    event LiquidityRemoved(address indexed provider, uint256 amountA, uint256 amountB, uint256 shares);
    event Swap(address indexed sender, address indexed tokenIn, uint256 amountIn, uint256 amountOut, address indexed to);

    constructor(IERC20 a, IERC20 b) ERC20("MiniAMM LP", "MLP") {
        require(address(a) != address(0) && address(b) != address(0), "zero token");
        require(address(a) != address(b), "identical tokens");
        tokenA = a;
        tokenB = b;
    }

    // ============================================================
    //  YOUR CODE STARTS HERE
    // ============================================================

    // ------------------------------------------------------------
    // STEP 1 — pure math (no state)
    // quote: how much of the OTHER token keeps the pool ratio.   amountIn * reserveOut / reserveIn
    //   reverts if amountIn == 0 or any reserve == 0.
    // getAmountOut: the Uniswap V2 formula with a 0.3% fee (use FEE_NUMERATOR / FEE_DENOMINATOR):
    //   inWithFee = amountIn * 997
    //   out = inWithFee * reserveOut / (reserveIn * 1000 + inWithFee)       (integer division, rounds down)
    //   reverts if amountIn == 0 or any reserve == 0.
    // ------------------------------------------------------------
    /// @notice Returns the proportional amount of the other token without a swap fee.
    function quote(uint256 amountIn, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256) {
        require(amountIn > 0 && reserveIn > 0 && reserveOut > 0, "invalid quote");
        return amountIn * reserveOut / reserveIn;
    }

    /// @notice Returns exact-input swap output after the 0.3% fee, rounded down.
    function getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256) {
        require(amountIn > 0 && reserveIn > 0 && reserveOut > 0, "invalid swap amounts");
        uint256 inWithFee = amountIn * FEE_NUMERATOR;
        return inWithFee * reserveOut / (reserveIn * FEE_DENOMINATOR + inWithFee);
    }

    // ------------------------------------------------------------
    // STEP 2 — add liquidity (caller must `approve` both tokens first)
    // Both desired amounts must be > 0.
    // FIRST deposit (totalSupply() == 0): used = desired amounts,
    //     shares = sqrt(usedA * usedB)   (use Math.sqrt)   -> must be > MINIMUM_LIQUIDITY,
    //     mint MINIMUM_LIQUIDITY of them to DEAD (locked forever) and the REST to the caller.
    // NEXT deposits: keep the pool ratio. Take the amountADesired and compute
    //     optimalB = quote(amountADesired, reserveA, reserveB).
    //     If optimalB <= amountBDesired: used = (amountADesired, optimalB)
    //     else: optimalA = quote(amountBDesired, reserveB, reserveA); used = (optimalA, amountBDesired)
    //     shares = min( usedA * totalSupply / reserveA , usedB * totalSupply / reserveB )
    // Always: shares > 0 and shares >= minShares. Pull ONLY the used amounts (safeTransferFrom),
    // mint the shares, reserveA += usedA, reserveB += usedB, emit LiquidityAdded.
    // ------------------------------------------------------------
    /// @notice Deposits only the optimal amounts and mints LP shares to the caller.
    function addLiquidity(uint256 amountADesired, uint256 amountBDesired, uint256 minShares)
        external
        nonReentrant
        returns (uint256 usedA, uint256 usedB, uint256 shares)
    {
        require(amountADesired > 0 && amountBDesired > 0, "zero amount");
        uint256 supply = totalSupply();
        if (supply == 0) {
            usedA = amountADesired;
            usedB = amountBDesired;
            uint256 root = Math.sqrt(usedA * usedB);
            require(root > MINIMUM_LIQUIDITY, "initial liquidity too small");
            shares = root - MINIMUM_LIQUIDITY;
        } else {
            uint256 optimalB = quote(amountADesired, reserveA, reserveB);
            if (optimalB <= amountBDesired) {
                (usedA, usedB) = (amountADesired, optimalB);
            } else {
                (usedA, usedB) = (quote(amountBDesired, reserveB, reserveA), amountBDesired);
            }
            shares = Math.min(usedA * supply / reserveA, usedB * supply / reserveB);
        }
        require(shares > 0 && shares >= minShares, "insufficient shares");
        tokenA.safeTransferFrom(msg.sender, address(this), usedA);
        tokenB.safeTransferFrom(msg.sender, address(this), usedB);
        if (supply == 0) _mint(DEAD, MINIMUM_LIQUIDITY);
        _mint(msg.sender, shares);
        reserveA += usedA;
        reserveB += usedB;
        emit LiquidityAdded(msg.sender, usedA, usedB, shares);
    }

    // ------------------------------------------------------------
    // STEP 3 — remove liquidity
    // amountA = shares * reserveA / totalSupply,  amountB = shares * reserveB / totalSupply   (round down)
    // Revert if shares == 0, if any amount rounds to 0, or if amountA < minAmountA / amountB < minAmountB.
    // Burn the caller's shares (_burn), reduce reserves, send tokens to the caller, emit LiquidityRemoved.
    // ------------------------------------------------------------
    /// @notice Burns caller shares and returns proportional reserves subject to minimums.
    function removeLiquidity(uint256 shares, uint256 minAmountA, uint256 minAmountB)
        external
        nonReentrant
        returns (uint256 amountA, uint256 amountB)
    {
        require(shares > 0, "zero shares");
        uint256 supply = totalSupply();
        require(supply > 0, "empty pool");
        amountA = shares * reserveA / supply;
        amountB = shares * reserveB / supply;
        require(amountA > 0 && amountB > 0, "zero output");
        require(amountA >= minAmountA && amountB >= minAmountB, "slippage");
        _burn(msg.sender, shares);
        reserveA -= amountA;
        reserveB -= amountB;
        tokenA.safeTransfer(msg.sender, amountA);
        tokenB.safeTransfer(msg.sender, amountB);
        emit LiquidityRemoved(msg.sender, amountA, amountB, shares);
    }

    // ------------------------------------------------------------
    // STEP 4 — swap an exact input amount
    // tokenIn must be tokenA or tokenB. `to` != address(0). Reverts if there is no liquidity.
    // amountOut = getAmountOut(amountIn, reserveIn, reserveOut); revert if amountOut == 0 or < minAmountOut.
    // Pull amountIn from the caller, UPDATE THE RESERVES, and only then send amountOut to `to`.
    // Emit Swap.
    // ------------------------------------------------------------
    /// @notice Swaps exact input for the other token and sends output to the recipient.
    function swap(IERC20 tokenIn, uint256 amountIn, uint256 minAmountOut, address to)
        external
        nonReentrant
        returns (uint256 amountOut)
    {
        require(tokenIn == tokenA || tokenIn == tokenB, "invalid token");
        require(to != address(0), "zero recipient");
        bool aToB = tokenIn == tokenA;
        amountOut = aToB ? getAmountOut(amountIn, reserveA, reserveB)
                         : getAmountOut(amountIn, reserveB, reserveA);
        require(amountOut > 0 && amountOut >= minAmountOut, "insufficient output");
        tokenIn.safeTransferFrom(msg.sender, address(this), amountIn);
        if (aToB) {
            reserveA += amountIn;
            reserveB -= amountOut;
            tokenB.safeTransfer(to, amountOut);
        } else {
            reserveB += amountIn;
            reserveA -= amountOut;
            tokenA.safeTransfer(to, amountOut);
        }
        emit Swap(msg.sender, address(tokenIn), amountIn, amountOut, to);
    }

    // ------------------------------------------------------------
    // STEP 5 — security (no new function!)
    // Make addLiquidity / removeLiquidity / swap safe against re-entrancy:
    // ReentrancyGuard is already imported and inherited -> use the `nonReentrant` modifier AND keep the order
    // "checks -> effects (update reserves) -> interactions (token transfers out)".
    // The hidden tests attack your pool with a token that calls back into it.
    // ------------------------------------------------------------

    // ------------------------------------------------------------
    // BONUS 1 — getAmountIn: the inverse question "how much must I pay to receive exactly amountOut?"
    //   numerator   = reserveIn * amountOut * 1000
    //   denominator = (reserveOut - amountOut) * 997
    //   result      = numerator / denominator + 1          (the +1 rounds UP, in favour of the pool)
    //   reverts if amountOut == 0, reserveIn == 0 or amountOut >= reserveOut.
    // ------------------------------------------------------------
    /// @notice Returns sufficient input for a desired output, rounding in favor of the pool.
    function getAmountIn(uint256 amountOut, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256) {
        require(amountOut > 0 && reserveIn > 0 && amountOut < reserveOut, "invalid output");
        return reserveIn * amountOut * FEE_DENOMINATOR / ((reserveOut - amountOut) * FEE_NUMERATOR) + 1;
    }

    // ------------------------------------------------------------
    // BONUS 2 — donations
    // Somebody can send tokens straight to the pool (no function call). The pool must not care (reserves are
    // internal accounting), but there should be a way to handle it:
    //   sync():     reserveA / reserveB := the pool's real token balances.
    //   skim(to):   sends (balance - reserve) of each token to `to`.  Both are callable by anyone.
    // ------------------------------------------------------------
    /// @notice Updates internal reserves to actual token balances.
    function sync() external nonReentrant {
        reserveA = tokenA.balanceOf(address(this));
        reserveB = tokenB.balanceOf(address(this));
    }

    /// @notice Transfers excess balances without changing internal reserves.
    function skim(address to) external nonReentrant {
        require(to != address(0), "zero recipient");
        uint256 excessA = tokenA.balanceOf(address(this)) - reserveA;
        uint256 excessB = tokenB.balanceOf(address(this)) - reserveB;
        if (excessA > 0) tokenA.safeTransfer(to, excessA);
        if (excessB > 0) tokenB.safeTransfer(to, excessB);
    }
}
