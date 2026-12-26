// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title AgentJobEscrow
/// @notice Escrow for AI-agent / creator jobs on QMS Testnet.
/// @dev Design goals:
///  - A client cannot take the money back after delivery: disputes are
///    resolved only by a neutral arbiter named at job creation, never by
///    the client or the agent.
///  - Funds can never lock forever: if the client stays silent past the
///    review period the agent claims payment; if an arbiter stays silent
///    past the dispute timeout the agent claims payment; if the agent
///    never delivers, anyone can refund the client after the deadline.
contract AgentJobEscrow {
    enum State {
        None,
        Funded,
        Submitted,
        Disputed,
        Released,
        Refunded
    }

    struct Job {
        address client;
        address agent;
        address arbiter; // address(0) = no dispute route, auto-release only
        uint256 amount;
        uint64 deadline; // agent must submit before this
        uint64 reviewPeriod; // seconds the client has to review after submit
        uint64 submittedAt;
        uint64 disputedAt;
        bytes32 taskHash;
        bytes32 resultHash;
        State state;
    }

    uint64 public constant MIN_REVIEW_PERIOD = 60;
    uint64 public constant MAX_REVIEW_PERIOD = 30 days;
    uint64 public constant DISPUTE_TIMEOUT = 14 days;

    mapping(uint256 => Job) public jobs;
    uint256 public nextJobId = 1;

    uint256 private _lock = 1;

    event JobCreated(
        uint256 indexed jobId,
        address indexed client,
        address indexed agent,
        address arbiter,
        uint256 amount,
        uint64 deadline,
        uint64 reviewPeriod,
        bytes32 taskHash
    );
    event ResultSubmitted(uint256 indexed jobId, address indexed agent, bytes32 resultHash, uint64 reviewEndsAt);
    event PaymentReleased(uint256 indexed jobId, address indexed agent, uint256 amount);
    event PaymentClaimed(uint256 indexed jobId, address indexed agent, uint256 amount);
    event JobDisputed(uint256 indexed jobId, address indexed client);
    event DisputeResolved(uint256 indexed jobId, address indexed arbiter, bool paidAgent);
    event JobRefunded(uint256 indexed jobId, address indexed client, uint256 amount);
    event JobCancelled(uint256 indexed jobId, address indexed client, uint256 amount);
    event DeadlineExtended(uint256 indexed jobId, uint64 oldDeadline, uint64 newDeadline);

    error ZeroAgent();
    error AgentIsClient();
    error ArbiterNotNeutral();
    error ZeroAmount();
    error DeadlineInPast();
    error BadReviewPeriod();
    error JobNotFound(uint256 jobId);
    error WrongState(uint256 jobId, State state);
    error NotClient(uint256 jobId);
    error NotAgent(uint256 jobId);
    error NotArbiter(uint256 jobId);
    error NoArbiter(uint256 jobId);
    error DeadlinePassed(uint256 jobId);
    error DeadlineNotReached(uint256 jobId);
    error ReviewNotOver(uint256 jobId, uint64 reviewEndsAt);
    error ReviewOver(uint256 jobId);
    error DisputeNotTimedOut(uint256 jobId, uint64 claimableAt);
    error EmptyResultHash();
    error TransferFailed();
    error Reentrant();

    modifier nonReentrant() {
        if (_lock != 1) revert Reentrant();
        _lock = 2;
        _;
        _lock = 1;
    }

    /// @param agent Worker that gets paid on delivery.
    /// @param arbiter Neutral dispute resolver, or address(0) for none.
    ///        Must differ from both client and agent when set.
    /// @param deadline Unix time by which the agent must submit.
    /// @param reviewPeriod Seconds after submission during which the client
    ///        may release early or dispute; afterwards the agent can claim.
    /// @param taskHash Hash of the task specification (spec stays off-chain).
    function createJob(
        address agent,
        address arbiter,
        uint64 deadline,
        uint64 reviewPeriod,
        bytes32 taskHash
    ) external payable returns (uint256 jobId) {
        if (agent == address(0)) revert ZeroAgent();
        if (agent == msg.sender) revert AgentIsClient();
        if (arbiter != address(0) && (arbiter == msg.sender || arbiter == agent)) {
            revert ArbiterNotNeutral();
        }
        if (msg.value == 0) revert ZeroAmount();
        if (deadline <= block.timestamp) revert DeadlineInPast();
        if (reviewPeriod < MIN_REVIEW_PERIOD || reviewPeriod > MAX_REVIEW_PERIOD) {
            revert BadReviewPeriod();
        }

        jobId = nextJobId++;
        jobs[jobId] = Job({
            client: msg.sender,
            agent: agent,
            arbiter: arbiter,
            amount: msg.value,
            deadline: deadline,
            reviewPeriod: reviewPeriod,
            submittedAt: 0,
            disputedAt: 0,
            taskHash: taskHash,
            resultHash: bytes32(0),
            state: State.Funded
        });

        emit JobCreated(jobId, msg.sender, agent, arbiter, msg.value, deadline, reviewPeriod, taskHash);
    }

    function submitResult(uint256 jobId, bytes32 resultHash) external {
        Job storage job = _job(jobId);
        if (msg.sender != job.agent) revert NotAgent(jobId);
        if (job.state != State.Funded) revert WrongState(jobId, job.state);
        if (block.timestamp > job.deadline) revert DeadlinePassed(jobId);
        if (resultHash == bytes32(0)) revert EmptyResultHash();

        job.resultHash = resultHash;
        job.submittedAt = uint64(block.timestamp);
        job.state = State.Submitted;

        emit ResultSubmitted(jobId, msg.sender, resultHash, uint64(block.timestamp) + job.reviewPeriod);
    }

    /// @notice Client approves the delivery and pays the agent.
    function releasePayment(uint256 jobId) external nonReentrant {
        Job storage job = _job(jobId);
        if (msg.sender != job.client) revert NotClient(jobId);
        if (job.state != State.Submitted && job.state != State.Disputed) {
            revert WrongState(jobId, job.state);
        }
        uint256 amount = job.amount;
        _payAgent(job);
        emit PaymentReleased(jobId, job.agent, amount);
    }

    /// @notice Agent claims payment when the client stayed silent for the
    ///         whole review period, or when an arbiter stayed silent for
    ///         the whole dispute timeout. This is what stops funds from
    ///         locking forever.
    function claimPayment(uint256 jobId) external nonReentrant {
        Job storage job = _job(jobId);
        if (msg.sender != job.agent) revert NotAgent(jobId);

        if (job.state == State.Submitted) {
            uint64 reviewEndsAt = job.submittedAt + job.reviewPeriod;
            if (block.timestamp < reviewEndsAt) revert ReviewNotOver(jobId, reviewEndsAt);
        } else if (job.state == State.Disputed) {
            uint64 claimableAt = job.disputedAt + DISPUTE_TIMEOUT;
            if (block.timestamp < claimableAt) revert DisputeNotTimedOut(jobId, claimableAt);
        } else {
            revert WrongState(jobId, job.state);
        }

        uint256 amount = job.amount;
        _payAgent(job);
        emit PaymentClaimed(jobId, job.agent, amount);
    }

    /// @notice Client disputes a delivery during the review period.
    ///         Only possible when a neutral arbiter was named at creation;
    ///         the client can never resolve their own dispute.
    function disputeJob(uint256 jobId) external {
        Job storage job = _job(jobId);
        if (msg.sender != job.client) revert NotClient(jobId);
        if (job.state != State.Submitted) revert WrongState(jobId, job.state);
        if (job.arbiter == address(0)) revert NoArbiter(jobId);
        if (block.timestamp >= job.submittedAt + job.reviewPeriod) revert ReviewOver(jobId);

        job.state = State.Disputed;
        job.disputedAt = uint64(block.timestamp);
        emit JobDisputed(jobId, msg.sender);
    }

    /// @notice Only the neutral arbiter resolves a dispute.
    function resolveDispute(uint256 jobId, bool payAgent) external nonReentrant {
        Job storage job = _job(jobId);
        if (msg.sender != job.arbiter) revert NotArbiter(jobId);
        if (job.state != State.Disputed) revert WrongState(jobId, job.state);

        uint256 amount = job.amount;
        emit DisputeResolved(jobId, msg.sender, payAgent);
        if (payAgent) {
            _payAgent(job);
            emit PaymentReleased(jobId, job.agent, amount);
        } else {
            _refundClient(job);
            emit JobRefunded(jobId, job.client, amount);
        }
    }

    /// @notice Anyone can refund the client if the agent never delivered
    ///         by the deadline. Funds only ever return to the client.
    function refundExpired(uint256 jobId) external nonReentrant {
        Job storage job = _job(jobId);
        if (job.state != State.Funded) revert WrongState(jobId, job.state);
        if (block.timestamp <= job.deadline) revert DeadlineNotReached(jobId);
        uint256 amount = job.amount;
        _refundClient(job);
        emit JobRefunded(jobId, job.client, amount);
    }

    /// @notice Client cancels before any delivery and takes the funds back.
    function cancelJob(uint256 jobId) external nonReentrant {
        Job storage job = _job(jobId);
        if (msg.sender != job.client) revert NotClient(jobId);
        if (job.state != State.Funded) revert WrongState(jobId, job.state);
        uint256 amount = job.amount;
        _refundClient(job);
        emit JobCancelled(jobId, job.client, amount);
    }

    function extendDeadline(uint256 jobId, uint64 newDeadline) external {
        Job storage job = _job(jobId);
        if (msg.sender != job.client) revert NotClient(jobId);
        if (job.state != State.Funded) revert WrongState(jobId, job.state);
        if (newDeadline <= job.deadline || newDeadline <= block.timestamp) revert DeadlineInPast();
        uint64 oldDeadline = job.deadline;
        job.deadline = newDeadline;
        emit DeadlineExtended(jobId, oldDeadline, newDeadline);
    }

    function getJob(uint256 jobId) external view returns (Job memory) {
        return jobs[jobId];
    }

    function _job(uint256 jobId) internal view returns (Job storage job) {
        job = jobs[jobId];
        if (job.state == State.None) revert JobNotFound(jobId);
    }

    function _payAgent(Job storage job) internal {
        uint256 amount = job.amount;
        job.amount = 0;
        job.state = State.Released;
        (bool ok, ) = job.agent.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }

    function _refundClient(Job storage job) internal {
        uint256 amount = job.amount;
        job.amount = 0;
        job.state = State.Refunded;
        (bool ok, ) = job.client.call{value: amount}("");
        if (!ok) revert TransferFailed();
    }
}
