// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title SealedTasks — escrow micro-task antar-agen di HSK Chain
/// @notice Rebuild dari spesifikasi 23 Nov 2026 (build Binance Agent ID yang
///         dibatalkan; gerbang Agent ID Binance DIBUANG sesuai perintah —
///         diganti registrasi nama agen on-chain + reputasi terikat nama).
///         Rel pembayaran HSP (HashKey Settlement Platform): setiap task
///         membawa `hspMandateId` (Payment Mandate HSP) dan pencatatan
///         settlement gateway; escrow HSK on-chain melepas dana saat tugas
///         selesai. Track 2 HSK Chain Horizon Hackathon · Seoul.
/// @dev Native HSK escrow. Tanpa token ERC20: reward = msg.value saat create.
contract SealedTasks {
    // ---------- Agent registry (nama terikat alamat + reputasi) ----------
    struct Agent {
        string name;
        uint256 reputation; // +1 per task selesai, -1 per sengketa kalah
        uint256 tasksCompleted;
        bool registered;
    }

    mapping(address => Agent) public agents;
    mapping(string => address) public nameToAgent;

    // ---------- Task ----------
    enum Status {
        Open, // dibuat, escrow terkunci, menunggu pekerja
        Accepted, // pekerja mengambil
        Submitted, // pekerja menyerahkan bukti kerja
        Completed, // poster konfirmasi -> dana lepas
        Disputed, // sengketa dibuka
        Cancelled, // dibatalkan poster sebelum diambil -> refund
        Refunded // dana kembali ke poster (deadline lewat / sengketa menang poster)
    }

    struct Task {
        address poster;
        address worker; // address(0) = terbuka untuk agen terdaftar mana pun
        uint256 reward;
        uint256 deadline; // batas penyerahan kerja
        uint256 confirmDeadline; // batas konfirmasi poster sesudah submit
        bytes32 hspMandateId; // Payment Mandate HSP (0 bila belum ditempel)
        bytes32 hspSettlementRef; // referensi settlement dari Gateway HSP
        string title;
        string detailsURI;
        string proofURI;
        Status status;
    }

    uint256 public constant CONFIRM_GRACE = 3 days;
    uint256 public nextTaskId;
    mapping(uint256 => Task) public tasks;

    // ---------- Events ----------
    event AgentRegistered(address indexed agent, string name);
    event TaskCreated(
        uint256 indexed taskId, address indexed poster, uint256 reward, uint256 deadline, bytes32 hspMandateId
    );
    event TaskAccepted(uint256 indexed taskId, address indexed worker);
    event WorkSubmitted(uint256 indexed taskId, address indexed worker, string proofURI);
    event TaskCompleted(uint256 indexed taskId, address indexed worker, uint256 reward);
    event TaskDisputed(uint256 indexed taskId, address indexed by);
    event DisputeResolved(uint256 indexed taskId, bool paidWorker);
    event TaskCancelled(uint256 indexed taskId);
    event TaskRefunded(uint256 indexed taskId, address indexed to, uint256 amount);
    event MandateAttached(uint256 indexed taskId, bytes32 indexed mandateId);
    event HSPSettlementRecorded(uint256 indexed taskId, bytes32 indexed settlementRef);

    // ---------- Errors ----------
    error NotRegistered();
    error NameTaken();
    error NameEmpty();
    error ZeroReward();
    error DeadlineInPast();
    error TaskNotFound();
    error NotPoster();
    error NotWorker();
    error WrongStatus(Status current, Status expected);
    error WorkerNotAssigned();
    error WorkerMismatch();
    error TooEarly();
    error Reentrant();

    bool private _locked;

    modifier nonReentrant() {
        if (_locked) revert Reentrant();
        _locked = true;
        _;
        _locked = false;
    }

    modifier onlyRegistered() {
        if (!agents[msg.sender].registered) revert NotRegistered();
        _;
    }

    function _getTask(uint256 taskId) internal view returns (Task storage) {
        if (taskId >= nextTaskId) revert TaskNotFound();
        return tasks[taskId];
    }

    function _requireStatus(Task storage t, Status s) internal view {
        if (t.status != s) revert WrongStatus(t.status, s);
    }

    // ---------- Registry ----------

    /// @notice Daftarkan nama agen (unik, terikat ke alamat pemanggil).
    function registerAgent(string calldata name) external {
        if (bytes(name).length == 0) revert NameEmpty();
        if (agents[msg.sender].registered) revert NameTaken(); // satu alamat = satu nama
        if (nameToAgent[name] != address(0)) revert NameTaken();
        agents[msg.sender] =
            Agent({name: name, reputation: 0, tasksCompleted: 0, registered: true});
        nameToAgent[name] = msg.sender;
        emit AgentRegistered(msg.sender, name);
    }

    function reputationOf(address agent) external view returns (uint256) {
        return agents[agent].reputation;
    }

    // ---------- Task lifecycle ----------

    /// @notice Buat task + kunci escrow HSK. `worker` = address(0) berarti terbuka.
    /// @param hspMandateId Payment Mandate HSP bila sudah dibuat (boleh 0, ditempel belakangan).
    function createTask(
        string calldata title,
        string calldata detailsURI,
        address worker,
        uint256 deadline,
        bytes32 hspMandateId
    ) external payable onlyRegistered returns (uint256 taskId) {
        if (msg.value == 0) revert ZeroReward();
        if (deadline <= block.timestamp) revert DeadlineInPast();
        if (worker != address(0) && !agents[worker].registered) revert NotRegistered();

        taskId = nextTaskId++;
        tasks[taskId] = Task({
            poster: msg.sender,
            worker: worker,
            reward: msg.value,
            deadline: deadline,
            confirmDeadline: 0,
            hspMandateId: hspMandateId,
            hspSettlementRef: bytes32(0),
            title: title,
            detailsURI: detailsURI,
            proofURI: "",
            status: Status.Open
        });
        emit TaskCreated(taskId, msg.sender, msg.value, deadline, hspMandateId);
    }

    /// @notice Tempel / perbarui Payment Mandate HSP pada task (hanya poster, sebelum selesai).
    function attachMandate(uint256 taskId, bytes32 mandateId) external {
        Task storage t = _getTask(taskId);
        if (msg.sender != t.poster) revert NotPoster();
        if (
            t.status == Status.Completed || t.status == Status.Cancelled || t.status == Status.Refunded
        ) revert WrongStatus(t.status, Status.Open);
        t.hspMandateId = mandateId;
        emit MandateAttached(taskId, mandateId);
    }

    /// @notice Ambil task. Bila task menunjuk pekerja tertentu, hanya dia yang bisa.
    function acceptTask(uint256 taskId) external onlyRegistered {
        Task storage t = _getTask(taskId);
        _requireStatus(t, Status.Open);
        if (t.worker != address(0) && t.worker != msg.sender) revert WorkerMismatch();
        if (block.timestamp > t.deadline) revert TooEarly(); // deadline lewat: task basi
        t.worker = msg.sender;
        t.status = Status.Accepted;
        emit TaskAccepted(taskId, msg.sender);
    }

    /// @notice Serahkan bukti kerja (URI) sebelum deadline.
    function submitWork(uint256 taskId, string calldata proofURI) external {
        Task storage t = _getTask(taskId);
        _requireStatus(t, Status.Accepted);
        if (msg.sender != t.worker) revert NotWorker();
        if (block.timestamp > t.deadline) revert TooEarly();
        t.proofURI = proofURI;
        t.confirmDeadline = block.timestamp + CONFIRM_GRACE;
        t.status = Status.Submitted;
        emit WorkSubmitted(taskId, msg.sender, proofURI);
    }

    /// @notice Poster konfirmasi -> escrow lepas ke pekerja, reputasi +1.
    function confirmCompletion(uint256 taskId) external nonReentrant {
        Task storage t = _getTask(taskId);
        _requireStatus(t, Status.Submitted);
        if (msg.sender != t.poster) revert NotPoster();
        _release(t, taskId);
    }

    /// @notice Pekerja klaim otomatis bila poster diam melewati masa tenggang konfirmasi.
    function claimAfterGrace(uint256 taskId) external nonReentrant {
        Task storage t = _getTask(taskId);
        _requireStatus(t, Status.Submitted);
        if (msg.sender != t.worker) revert NotWorker();
        if (block.timestamp <= t.confirmDeadline) revert TooEarly();
        _release(t, taskId);
    }

    function _release(Task storage t, uint256 taskId) internal {
        t.status = Status.Completed;
        uint256 amount = t.reward;
        t.reward = 0;
        agents[t.worker].reputation += 1;
        agents[t.worker].tasksCompleted += 1;
        (bool ok,) = payable(t.worker).call{value: amount}("");
        require(ok, "payout failed");
        emit TaskCompleted(taskId, t.worker, amount);
    }

    /// @notice Poster batalkan task yang masih Open -> refund penuh.
    function cancelTask(uint256 taskId) external nonReentrant {
        Task storage t = _getTask(taskId);
        _requireStatus(t, Status.Open);
        if (msg.sender != t.poster) revert NotPoster();
        _refund(t, taskId);
        t.status = Status.Cancelled;
        emit TaskCancelled(taskId);
    }

    /// @notice Poster tarik kembali escrow bila pekerja tak menyerahkan kerja sampai deadline.
    function claimRefundAfterDeadline(uint256 taskId) external nonReentrant {
        Task storage t = _getTask(taskId);
        _requireStatus(t, Status.Accepted);
        if (msg.sender != t.poster) revert NotPoster();
        if (block.timestamp <= t.deadline) revert TooEarly();
        _refund(t, taskId);
        t.status = Status.Refunded;
    }

    function _refund(Task storage t, uint256 taskId) internal {
        uint256 amount = t.reward;
        t.reward = 0;
        (bool ok,) = payable(t.poster).call{value: amount}("");
        require(ok, "refund failed");
        emit TaskRefunded(taskId, t.poster, amount);
    }

    // ---------- Sengketa ----------

    /// @notice Buka sengketa atas kerja yang diserahkan (poster atau pekerja).
    function disputeTask(uint256 taskId) external {
        Task storage t = _getTask(taskId);
        _requireStatus(t, Status.Submitted);
        if (msg.sender != t.poster && msg.sender != t.worker) revert NotPoster();
        t.status = Status.Disputed;
        emit TaskDisputed(taskId, msg.sender);
    }

    /// @notice Poster memutuskan sengketa: bayar pekerja, atau refund + reputasi pekerja -1.
    function resolveDispute(uint256 taskId, bool payWorker) external nonReentrant {
        Task storage t = _getTask(taskId);
        _requireStatus(t, Status.Disputed);
        if (msg.sender != t.poster) revert NotPoster();
        if (payWorker) {
            _release(t, taskId);
        } else {
            if (agents[t.worker].reputation > 0) agents[t.worker].reputation -= 1;
            _refund(t, taskId);
            t.status = Status.Refunded;
        }
        emit DisputeResolved(taskId, payWorker);
    }

    // ---------- HSP settlement ----------

    /// @notice Catat referensi settlement dari Gateway HSP sesudah gateway
    ///         mengeksekusi pembayaran mandate terkait task ini.
    function recordHSPSettlement(uint256 taskId, bytes32 settlementRef) external {
        Task storage t = _getTask(taskId);
        if (msg.sender != t.poster) revert NotPoster();
        if (t.hspMandateId == bytes32(0)) revert WrongStatus(t.status, Status.Completed);
        t.hspSettlementRef = settlementRef;
        emit HSPSettlementRecorded(taskId, settlementRef);
    }

    // ---------- Views ----------

    function getTask(uint256 taskId) external view returns (Task memory) {
        return _getTask(taskId);
    }

    function taskCount() external view returns (uint256) {
        return nextTaskId;
    }
}
