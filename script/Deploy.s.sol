// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import "../src/SealedTasks.sol";

/// @notice Deploy SealedTasks ke HSK testnet (chain 133).
/// @dev Jalankan: forge script script/Deploy.s.sol --rpc-url hsk_testnet --broadcast
///      Private key deployer dibaca dari env DEPLOYER_PK (file mode-600, jangan dicetak).
contract Deploy is Script {
    function run() external returns (SealedTasks deployed) {
        uint256 pk = vm.envUint("DEPLOYER_PK");
        vm.startBroadcast(pk);
        deployed = new SealedTasks();
        vm.stopBroadcast();
        console2.log("SealedTasks deployed at:", address(deployed));
        console2.log("Deployer:", vm.addr(pk));
    }
}
