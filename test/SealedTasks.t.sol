// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Test.sol";
import "../src/SealedTasks.sol";

contract SealedTasksTest is Test {
    SealedTasks tasks;

    address poster = makeAddr("poster");
    address worker = makeAddr("worker");
    address stranger = makeAddr("stranger");
    address worker2 = makeAddr("worker2");

    uint256 constant REWARD = 0.1 ether;
    bytes32 constant MANDATE = bytes32(uint256(0xabc123));

    function setUp() public {
        tasks = new SealedTasks();
        vm.deal(poster, 10 ether);
        vm.deal(worker, 10 ether);
        vm.deal(worker2, 10 ether);
        vm.deal(stranger, 10 ether);
        vm.prank(poster);
        tasks.registerAgent("poster-agent");
        vm.prank(worker);
        tasks.registerAgent("worker-agent");
        vm.prank(worker2);
        tasks.registerAgent("worker2-agent");
    }

    function _createOpenTask() internal returns (uint256) {
        vm.prank(poster);
        return tasks.createTask{value: REWARD}(
            "Translate docs", "ipfs://details", address(0), block.timestamp + 7 days, MANDATE
        );
    }

    function _createAssignedTask() internal returns (uint256) {
        vm.prank(poster);
        return tasks.createTask{value: REWARD}(
            "Audit snippet", "ipfs://details2", worker, block.timestamp + 7 days, bytes32(0)
        );
    }

    // ---------- Registry ----------
    function test_registerAgent_setsNameAndReputation() public view {
        (string memory name, uint256 rep, uint256 done, bool reg) = tasks.agents(worker);
        assertEq(name, "worker-agent");
        assertEq(rep, 0);
        assertEq(done, 0);
        assertTrue(reg);
        assertEq(tasks.nameToAgent("worker-agent"), worker);
    }

    function test_registerAgent_rejectsDuplicateName() public {
        vm.prank(stranger);
        vm.expectRevert(SealedTasks.NameTaken.selector);
        tasks.registerAgent("worker-agent");
    }

    function test_registerAgent_rejectsSecondNameSameAddress() public {
        vm.prank(worker);
        vm.expectRevert(SealedTasks.NameTaken.selector);
        tasks.registerAgent("another-name");
    }

    function test_registerAgent_rejectsEmptyName() public {
        vm.prank(stranger);
        vm.expectRevert(SealedTasks.NameEmpty.selector);
        tasks.registerAgent("");
    }

    function test_createTask_requiresRegisteredPoster() public {
        vm.prank(stranger);
        vm.expectRevert(SealedTasks.NotRegistered.selector);
        tasks.createTask{value: REWARD}("t", "u", address(0), block.timestamp + 1 days, bytes32(0));
    }

    // ---------- Create ----------
    function test_createTask_locksEscrowAndEmits() public {
        uint256 before = address(tasks).balance;
        uint256 id = _createOpenTask();
        assertEq(address(tasks).balance, before + REWARD);
        SealedTasks.Task memory t = tasks.getTask(id);
        assertEq(t.poster, poster);
        assertEq(t.reward, REWARD);
        assertEq(uint256(t.status), uint256(SealedTasks.Status.Open));
        assertEq(t.hspMandateId, MANDATE);
        assertEq(t.worker, address(0));
    }

    function test_createTask_rejectsZeroReward() public {
        vm.prank(poster);
        vm.expectRevert(SealedTasks.ZeroReward.selector);
        tasks.createTask("t", "u", address(0), block.timestamp + 1 days, bytes32(0));
    }

    function test_createTask_rejectsPastDeadline() public {
        vm.prank(poster);
        vm.expectRevert(SealedTasks.DeadlineInPast.selector);
        tasks.createTask{value: REWARD}("t", "u", address(0), block.timestamp - 1, bytes32(0));
    }

    function test_createTask_rejectsUnregisteredAssignedWorker() public {
        vm.prank(poster);
        vm.expectRevert(SealedTasks.NotRegistered.selector);
        tasks.createTask{value: REWARD}("t", "u", stranger, block.timestamp + 1 days, bytes32(0));
    }

    function test_createTask_incrementsIds() public {
        uint256 a = _createOpenTask();
        uint256 b = _createOpenTask();
        assertEq(a, 0);
        assertEq(b, 1);
        assertEq(tasks.taskCount(), 2);
    }

    // ---------- Accept ----------
    function test_acceptTask_openTaskByAnyRegisteredAgent() public {
        uint256 id = _createOpenTask();
        vm.prank(worker2);
        tasks.acceptTask(id);
        SealedTasks.Task memory t = tasks.getTask(id);
        assertEq(t.worker, worker2);
        assertEq(uint256(t.status), uint256(SealedTasks.Status.Accepted));
    }

    function test_acceptTask_assignedOnlyByDesignatedWorker() public {
        uint256 id = _createAssignedTask();
        vm.prank(worker2);
        vm.expectRevert(SealedTasks.WorkerMismatch.selector);
        tasks.acceptTask(id);
        vm.prank(worker);
        tasks.acceptTask(id);
        assertEq(tasks.getTask(id).worker, worker);
    }

    function test_acceptTask_requiresRegistration() public {
        uint256 id = _createOpenTask();
        vm.prank(stranger);
        vm.expectRevert(SealedTasks.NotRegistered.selector);
        tasks.acceptTask(id);
    }

    function test_acceptTask_rejectsDoubleAccept() public {
        uint256 id = _createOpenTask();
        vm.prank(worker);
        tasks.acceptTask(id);
        vm.prank(worker2);
        vm.expectRevert(
            abi.encodeWithSelector(
                SealedTasks.WrongStatus.selector,
                SealedTasks.Status.Accepted,
                SealedTasks.Status.Open
            )
        );
        tasks.acceptTask(id);
    }

    function test_acceptTask_rejectsUnknownId() public {
        vm.prank(worker);
        vm.expectRevert(SealedTasks.TaskNotFound.selector);
        tasks.acceptTask(999);
    }

    // ---------- Submit / confirm ----------
    function _acceptedTask() internal returns (uint256) {
        uint256 id = _createOpenTask();
        vm.prank(worker);
        tasks.acceptTask(id);
        return id;
    }

    function test_submitWork_setsProofAndGrace() public {
        uint256 id = _acceptedTask();
        vm.prank(worker);
        tasks.submitWork(id, "ipfs://proof");
        SealedTasks.Task memory t = tasks.getTask(id);
        assertEq(t.proofURI, "ipfs://proof");
        assertEq(uint256(t.status), uint256(SealedTasks.Status.Submitted));
        assertEq(t.confirmDeadline, block.timestamp + 3 days);
    }

    function test_submitWork_onlyWorker() public {
        uint256 id = _acceptedTask();
        vm.prank(worker2);
        vm.expectRevert(SealedTasks.NotWorker.selector);
        tasks.submitWork(id, "ipfs://proof");
    }

    function test_submitWork_rejectsAfterDeadline() public {
        uint256 id = _acceptedTask();
        vm.warp(block.timestamp + 8 days);
        vm.prank(worker);
        vm.expectRevert(SealedTasks.TooEarly.selector);
        tasks.submitWork(id, "ipfs://proof");
    }

    function test_confirmCompletion_releasesEscrowAndReputation() public {
        uint256 id = _acceptedTask();
        vm.prank(worker);
        tasks.submitWork(id, "ipfs://proof");
        uint256 before = worker.balance;
        vm.prank(poster);
        tasks.confirmCompletion(id);
        assertEq(worker.balance, before + REWARD);
        assertEq(address(tasks).balance, 0);
        assertEq(tasks.reputationOf(worker), 1);
        assertEq(uint256(tasks.getTask(id).status), uint256(SealedTasks.Status.Completed));
        (, , uint256 done,) = tasks.agents(worker);
        assertEq(done, 1);
    }

    function test_confirmCompletion_onlyPoster() public {
        uint256 id = _acceptedTask();
        vm.prank(worker);
        tasks.submitWork(id, "ipfs://proof");
        vm.prank(worker);
        vm.expectRevert(SealedTasks.NotPoster.selector);
        tasks.confirmCompletion(id);
    }

    function test_claimAfterGrace_releasesWhenPosterSilent() public {
        uint256 id = _acceptedTask();
        vm.prank(worker);
        tasks.submitWork(id, "ipfs://proof");
        vm.warp(block.timestamp + 3 days + 1);
        uint256 before = worker.balance;
        vm.prank(worker);
        tasks.claimAfterGrace(id);
        assertEq(worker.balance, before + REWARD);
        assertEq(uint256(tasks.getTask(id).status), uint256(SealedTasks.Status.Completed));
    }

    function test_claimAfterGrace_rejectsBeforeGraceEnds() public {
        uint256 id = _acceptedTask();
        vm.prank(worker);
        tasks.submitWork(id, "ipfs://proof");
        vm.prank(worker);
        vm.expectRevert(SealedTasks.TooEarly.selector);
        tasks.claimAfterGrace(id);
    }

    // ---------- Cancel / refund ----------
    function test_cancelTask_refundsPoster() public {
        uint256 id = _createOpenTask();
        uint256 before = poster.balance;
        vm.prank(poster);
        tasks.cancelTask(id);
        assertEq(poster.balance, before + REWARD);
        assertEq(uint256(tasks.getTask(id).status), uint256(SealedTasks.Status.Cancelled));
    }

    function test_cancelTask_onlyPosterAndOnlyOpen() public {
        uint256 id = _createOpenTask();
        vm.prank(worker);
        vm.expectRevert(SealedTasks.NotPoster.selector);
        tasks.cancelTask(id);
        vm.prank(worker);
        tasks.acceptTask(id);
        vm.prank(poster);
        vm.expectRevert(
            abi.encodeWithSelector(
                SealedTasks.WrongStatus.selector,
                SealedTasks.Status.Accepted,
                SealedTasks.Status.Open
            )
        );
        tasks.cancelTask(id);
    }

    function test_claimRefundAfterDeadline_returnsEscrow() public {
        uint256 id = _acceptedTask();
        vm.warp(block.timestamp + 8 days);
        uint256 before = poster.balance;
        vm.prank(poster);
        tasks.claimRefundAfterDeadline(id);
        assertEq(poster.balance, before + REWARD);
        assertEq(uint256(tasks.getTask(id).status), uint256(SealedTasks.Status.Refunded));
    }

    function test_claimRefundAfterDeadline_rejectsTooEarly() public {
        uint256 id = _acceptedTask();
        vm.prank(poster);
        vm.expectRevert(SealedTasks.TooEarly.selector);
        tasks.claimRefundAfterDeadline(id);
    }

    // ---------- Dispute ----------
    function _submittedTask() internal returns (uint256) {
        uint256 id = _acceptedTask();
        vm.prank(worker);
        tasks.submitWork(id, "ipfs://proof");
        return id;
    }

    function test_disputeAndResolvePayWorker() public {
        uint256 id = _submittedTask();
        vm.prank(poster);
        tasks.disputeTask(id);
        assertEq(uint256(tasks.getTask(id).status), uint256(SealedTasks.Status.Disputed));
        uint256 before = worker.balance;
        vm.prank(poster);
        tasks.resolveDispute(id, true);
        assertEq(worker.balance, before + REWARD);
        assertEq(tasks.reputationOf(worker), 1);
        assertEq(uint256(tasks.getTask(id).status), uint256(SealedTasks.Status.Completed));
    }

    function test_disputeAndResolveRefundPosterPenalizesWorker() public {
        uint256 id = _submittedTask();
        // beri reputasi dulu: selesaikan satu task lain
        uint256 id2 = _acceptedTask();
        vm.prank(worker);
        tasks.submitWork(id2, "ipfs://proof2");
        vm.prank(poster);
        tasks.confirmCompletion(id2);
        assertEq(tasks.reputationOf(worker), 1);

        vm.prank(worker);
        tasks.disputeTask(id);
        uint256 before = poster.balance;
        vm.prank(poster);
        tasks.resolveDispute(id, false);
        assertEq(poster.balance, before + REWARD);
        assertEq(tasks.reputationOf(worker), 0);
        assertEq(uint256(tasks.getTask(id).status), uint256(SealedTasks.Status.Refunded));
    }

    function test_dispute_onlyParties() public {
        uint256 id = _submittedTask();
        vm.prank(stranger);
        vm.expectRevert(SealedTasks.NotPoster.selector);
        tasks.disputeTask(id);
    }

    function test_resolveDispute_onlyPoster() public {
        uint256 id = _submittedTask();
        vm.prank(poster);
        tasks.disputeTask(id);
        vm.prank(worker);
        vm.expectRevert(SealedTasks.NotPoster.selector);
        tasks.resolveDispute(id, true);
    }

    // ---------- HSP ----------
    function test_attachMandate_updatesField() public {
        uint256 id = _createAssignedTask(); // mandate 0
        bytes32 m = bytes32(uint256(0xdead));
        vm.prank(poster);
        tasks.attachMandate(id, m);
        assertEq(tasks.getTask(id).hspMandateId, m);
    }

    function test_attachMandate_onlyPoster() public {
        uint256 id = _createAssignedTask();
        vm.prank(worker);
        vm.expectRevert(SealedTasks.NotPoster.selector);
        tasks.attachMandate(id, bytes32(uint256(1)));
    }

    function test_recordHSPSettlement_storesRef() public {
        uint256 id = _createOpenTask(); // mandate MANDATE
        vm.prank(poster);
        tasks.recordHSPSettlement(id, bytes32(uint256(0x5e771e)));
        assertEq(tasks.getTask(id).hspSettlementRef, bytes32(uint256(0x5e771e)));
    }

    function test_recordHSPSettlement_rejectsWithoutMandate() public {
        uint256 id = _createAssignedTask(); // mandate 0
        vm.prank(poster);
        vm.expectRevert(
            abi.encodeWithSelector(
                SealedTasks.WrongStatus.selector,
                SealedTasks.Status.Open,
                SealedTasks.Status.Completed
            )
        );
        tasks.recordHSPSettlement(id, bytes32(uint256(1)));
    }
}
