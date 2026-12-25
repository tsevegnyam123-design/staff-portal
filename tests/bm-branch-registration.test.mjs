import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {test} from "node:test";

const html=readFileSync("index.html","utf8");
const js=html.match(/<script>([\s\S]*?)<\/script>/)?.[1];
const edge=readFileSync("supabase/functions/portal/index.ts","utf8");
const vercel=readFileSync("api/portal.js","utf8");
const sql=readFileSync("database/portal_v2_branch_manager_registration.sql","utf8");

test("BM has editable branch; Staff and SL stay locked to current manager branch",()=>{
  assert.ok(js);
  assert.doesNotThrow(()=>new Function(js));
  assert.match(html,/id="newBranch" maxlength="50" readonly required/);
  assert.match(js,/const isBM=role==="BM"/);
  assert.match(js,/branch\.readOnly=!isBM/);
  assert.match(js,/branch\.value=state\.data\?\.user\?\.branch_code/);
  assert.match(js,/branch:role==="BM"\?branch:undefined/);
});

test("BM goes to branch-manager RPC; Staff and SL remain existing employee registration",()=>{
  for(const api of [edge,vercel]){
    const segment=api.slice(api.indexOf('if (action === "createEmployee")'),
      api.indexOf('if (action === "resetPin")'));
    assert.match(segment,/if \(role === "BM"\)/);
    assert.match(segment,/portal_v2_create_branch_manager/);
    assert.match(segment,/p_creator: user\.employee_code/);
    assert.match(segment,/p_branch:branch/);
    assert.match(segment,/portal_v2_create_employee/);
    assert.match(segment,/p_branch:user\.branch_code/);
    assert.match(segment,/branch\.length <= 50/);
  }
});

test("BM is a real manager of the typed branch and SQL checks the creator",()=>{
  assert.match(sql,/access_role='manager' and is_active=true/);
  assert.match(sql,/branch_code,access_role,salary_role,level/);
  assert.match(sql,/'manager','BM',p_level/);
  assert.match(sql,/char_length\(branch_name\) not between 1 and 50/);
  assert.match(sql,/revoke all on function public\.portal_v2_create_branch_manager/);
  assert.match(sql,/to service_role/);
});
