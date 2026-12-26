const fs=require('fs');
const ganache=require('../../qarya/node_modules/ganache');
const {ethers}=require('../../qarya/node_modules/ethers');
const art=JSON.parse(fs.readFileSync(__dirname+'/../build/AgentJobEscrow.json','utf8'));
let pass=0,fail=0;
(async()=>{
 const server=ganache.server({logging:{quiet:true}}); await server.listen(0);
 const provider=new ethers.JsonRpcProvider(`http://127.0.0.1:${server.address().port}`);
 const [client,agent,arbiter,third]=await Promise.all([0,1,2,3].map(i=>provider.getSigner(i)));
 const [cA,aA,arA]=await Promise.all([client,agent,arbiter].map(s=>s.getAddress()));
 const c=await new ethers.ContractFactory(art.abi,art.bytecode,client).deploy();
 await c.waitForDeployment();
 const hash=ethers.keccak256(ethers.toUtf8Bytes('task'));
 const now=async()=>(await provider.getBlock('latest')).timestamp;
 const warp=async s=>{await provider.send('evm_increaseTime',[s]);await provider.send('evm_mine',[])};
 async function ok(label,fn){try{await (await fn()).wait();console.log('PASS',label);pass++}catch(e){console.log('FAIL',label,e.shortMessage||e.message.slice(0,100));fail++}}
 async function rev(label,fn){try{await (await fn()).wait();console.log('FAIL(no revert)',label);fail++}catch(e){console.log('PASS(reverts)',label);pass++}}
 const V={value:ethers.parseEther('0.1')};
 // job1: client self-dealing dispute must fail; arbiter resolves for agent
 await ok('create1 with arbiter',async()=>c.createJob(aA,arA,(await now())+3600,600,hash,V));
 await ok('submit1',()=>c.connect(agent).submitResult(1,hash));
 await ok('dispute1 by client',()=>c.disputeJob(1));
 await rev('client resolves own dispute -> refund (EXPLOIT)',()=>c.resolveDispute(1,false));
 await rev('agent resolves dispute',()=>c.connect(agent).resolveDispute(1,true));
 await ok('arbiter resolves pay agent',()=>c.connect(arbiter).resolveDispute(1,true));
 // job2: silent client -> agent claims after review
 await ok('create2 no arbiter',async()=>c.createJob(aA,ethers.ZeroAddress,(await now())+3600,600,hash,V));
 await ok('submit2',()=>c.connect(agent).submitResult(2,hash));
 await rev('dispute without arbiter',()=>c.disputeJob(2));
 await rev('claim before review ends',()=>c.connect(agent).claimPayment(2,{gasLimit:200000}));
 await warp(601);
 await ok('agent claims after silent review',()=>c.connect(agent).claimPayment(2,{gasLimit:200000}));
 // job3: no delivery -> refund expired by anyone
 await ok('create3',async()=>c.createJob(aA,ethers.ZeroAddress,(await now())+60,600,hash,V));
 await warp(61);
 await ok('refundExpired by third party',()=>c.connect(third).refundExpired(3));
 // job4: arbiter silent -> claim after dispute timeout
 await ok('create4',async()=>c.createJob(aA,arA,(await now())+3600,600,hash,V));
 await ok('submit4',()=>c.connect(agent).submitResult(4,hash));
 await ok('dispute4',()=>c.disputeJob(4));
 await rev('claim during dispute timeout',()=>c.connect(agent).claimPayment(4,{gasLimit:200000}));
 await warp(14*86400+1);
 await ok('claim after arbiter silence',()=>c.connect(agent).claimPayment(4,{gasLimit:200000}));
 // job5: cancel before delivery; arbiter=client rejected
 await rev('arbiter = client rejected',async()=>c.createJob(aA,cA,(await now())+3600,600,hash,V));
 await ok('create5',async()=>c.createJob(aA,ethers.ZeroAddress,(await now())+3600,600,hash,V));
 await ok('cancel5 by client',()=>c.cancelJob(5));
 console.log('contract balance (must be 0):',ethers.formatEther(await provider.getBalance(await c.getAddress())));
 console.log(`\n${pass} passed, ${fail} failed`);
 await server.close(); process.exit(fail?1:0);
})();
