// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;
import "remix_tests.sol";
import {MiniAMM} from "../src/MiniAMM.sol";
import {TestToken} from "../src/TestToken.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract MiniAMM_test {
    MiniAMM pool;
    TestToken a;
    TestToken b;
    function beforeEach() public {
        a = new TestToken("Token A", "TKA");
        b = new TestToken("Token B", "TKB");
        pool = new MiniAMM(a,b);
        a.approve(address(pool), type(uint256).max);
        b.approve(address(pool), type(uint256).max);
    }
    function seed() internal { pool.addLiquidity(1_000_000,4_000_000,0); }
    function testQuote() public { Assert.equal(pool.quote(100,1000,4000),400,"ratio"); }
    function testOutput90() public { Assert.equal(pool.getAmountOut(100,1000,1000),90,"output"); }
    function testOutputZero() public { Assert.equal(pool.getAmountOut(1,1000,1000),0,"round down"); }
    function testOutputLarge() public { Assert.equal(pool.getAmountOut(100000,1000000,4000000),362644,"output"); }
    function testOutputFourth() public { Assert.equal(pool.getAmountOut(10000,1000000,4000000),39486,"output"); }
    function testInverse() public { Assert.equal(pool.getAmountIn(90,1000,1000),100,"inverse"); }
    function testFirst() public { seed(); Assert.equal(pool.totalSupply(),2000000,"supply"); Assert.equal(pool.balanceOf(address(this)),1999000,"shares"); Assert.equal(pool.balanceOf(pool.DEAD()),1000,"locked"); }
    function testProportional() public { seed(); (uint x,uint y,uint z)=pool.addLiquidity(100000,400000,200000); Assert.equal(x,100000,"A"); Assert.equal(y,400000,"B"); Assert.equal(z,200000,"shares"); }
    function testExcessB() public { seed(); uint beforeB=b.balanceOf(address(this)); pool.addLiquidity(100000,500000,0); Assert.equal(beforeB-b.balanceOf(address(this)),400000,"only needed B"); }
    function testExcessA() public { seed(); uint beforeA=a.balanceOf(address(this)); pool.addLiquidity(200000,400000,0); Assert.equal(beforeA-a.balanceOf(address(this)),100000,"only needed A"); }
    function testRemove() public { seed(); (uint x,uint y)=pool.removeLiquidity(200000,100000,400000); Assert.equal(x,100000,"A"); Assert.equal(y,400000,"B"); }
    function testLastProvider() public { seed(); pool.removeLiquidity(1999000,0,0); Assert.equal(pool.totalSupply(),1000,"locked supply"); Assert.equal(pool.reserveA(),500,"A stays"); Assert.equal(pool.reserveB(),2000,"B stays"); }
    function testSwapA() public { seed(); Assert.equal(pool.swap(a,100000,362644,address(this)),362644,"A to B"); Assert.equal(pool.reserveA(),1100000,"A reserve"); }
    function testSwapB() public { seed(); Assert.equal(pool.swap(b,100000,0,address(this)),24318,"B to A"); }
    function testSlippage() public { seed(); try pool.swap(a,100000,362645,address(this)) returns(uint) { Assert.ok(false,"must revert"); } catch { Assert.equal(pool.reserveA(),1000000,"unchanged"); } }
    function testNoApproval() public { seed(); a.approve(address(pool),0); try pool.swap(a,100000,0,address(this)) returns(uint) { Assert.ok(false,"must revert"); } catch { Assert.equal(pool.reserveA(),1000000,"unchanged"); } }
    function testDonationAndSkim() public { seed(); a.transfer(address(pool),100); Assert.equal(pool.reserveA(),1000000,"internal reserve"); uint old=a.balanceOf(address(this)); pool.skim(address(this)); Assert.equal(a.balanceOf(address(this))-old,100,"excess"); }
    function testSync() public { seed(); a.transfer(address(pool),100); pool.sync(); Assert.equal(pool.reserveA(),1000100,"synced"); }
    function testInvariantSequence() public { seed(); for(uint i=0;i<40;i++){ uint k=pool.reserveA()*pool.reserveB(); uint n=1000+uint(keccak256(abi.encode(i)))%10000; pool.swap(i%2==0?IERC20(a):IERC20(b),n,0,address(this)); Assert.ok(pool.reserveA()*pool.reserveB()>=k,"k nondecreasing"); } }
    function testFuzzLikeOutput() public { for(uint i=0;i<100;i++){ uint x=1+uint(keccak256(abi.encode(i)))%1e18; uint r=1+uint(keccak256(abi.encode(i,x)))%1e18; Assert.ok(pool.getAmountOut(x,1000000,r)<r,"output below reserve"); } }
}
