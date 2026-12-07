# Mini-AMM

An educational Solidity constant-product automated market maker for one ERC-20 pair. The pool itself is an ERC-20 LP token (MLP). Unlike Uniswap V2, this project has no factory/router, flash swaps or price oracle. The swap fee is 0.3% and stays in the pool.

## Run in Remix

1. Open https://remix.ethereum.org and create a blank workspace.
2. Copy `src/` and `tests/` into it. Compile with Solidity 0.8.28 (OpenZeppelin 5.x imports are resolved by Remix; record the resolved version when submitting).
3. Choose Remix VM in Deploy & Run Transactions. Deploy `TestToken` twice with different names and symbols. Deploy `MiniAMM` with the two token addresses.
4. Approve the pool on both token contracts before adding liquidity or swapping. All inputs are raw token units (wei), not whole tokens. The examples use small raw integers for clarity.
5. Enable Solidity Unit Testing in Plugin Manager, select the `tests` directory and run `MiniAMM_test.sol`. Tests include deterministic pseudo-random samples, not native engine-driven fuzzing.

## Deriving the swap equation

```text
x * y = k
f = 997 / 1000
(x + f * dx) * (y - dy) = x * y
(x + f * dx) * dy = f * dx * y
dy = f * dx * y / (x + f * dx)
dy = floor(997 * dx * y / (1000 * x + 997 * dx))
```

The pricing equation uses the fee-adjusted input; the actual reserve receives the full input, so the product does not decrease during swaps.

## Price impact

Independent A-to-B swaps starting from reserves A=1,000,000 and B=4,000,000. Post-trade spot price in B per A is reserveB/reserveA. Each row starts from the same pool.

```text
Input A     Output B    Post-trade spot price (B/A)
0                 0     4.0000 |####################
10,000       39,486     3.9213 |####################
100,000     362,644     3.3067 |#################
500,000   1,330,663     1.7796 |#########
1,000,000 1,996,995     1.0015 |#####
```

Larger trades move the spot price further. The execution price differs from the spot price and includes the fee.

## Liquidity and security

- First deposit mints sqrt(A*B) shares, locks 1,000 raw shares at DEAD, and credits the remainder to the provider. This mitigates share-inflation attacks; it is not a universal guarantee against manipulation.
- Later deposits preserve the reserve ratio and pull only the needed amounts. Withdrawals burn shares and round outputs down.
- Slippage: minimum shares or minimum token outputs cause a revert if the result is too small.
- Reentrancy: state-changing pool methods use nonReentrant, and reserves are updated before outgoing transfers. SafeERC20 handles ERC-20 transfers. Failed transfers revert the whole transaction.
- Internal reserves ignore direct donations until permissionless sync; permissionless skim sends excess to a chosen address without changing reserves.

## Tests

**Verified in Remix: 20 passed, 0 failed (1.82 s in the recorded run).**

![Remix test results](screenshots/tests-passed.png)

20 Remix Solidity tests cover arithmetic, first and later deposits, unused tokens, withdrawals, locked shares, both swap directions, slippage, missing approval, donations, sync and skim. A 40-swap deterministic sequence checks the constant-product invariant and 100 deterministic pseudo-random samples check output < reserveOut. These are reproducible property checks, not a substitute for native Foundry fuzzing or an audit.

## Limitations

No fee-on-transfer or rebasing tokens. No sandwich-attack protection beyond user-defined minimum output. No deadline, oracle, router or flash swaps. Very large arithmetic inputs can overflow and revert under Solidity checked arithmetic. Public sync and skim may alter donation handling. Not audited; not for production use.

## License

MIT.

### Optional native Foundry fuzzing

With Foundry and Git installed, clone the repository and run `forge install OpenZeppelin/openzeppelin-contracts@v5.2.0`, then `forge test`. The native Foundry tests have not yet been executed; the verified result above refers only to Remix. The `test/` directory contains native parameterized fuzz tests for output bounds and 40-swap invariant sequences. The `tests/` directory is for Remix only. The Foundry sequence checks the invariant in a fuzz test, not a stateful `invariant_` handler.
