import test from 'node:test';
import assert from 'node:assert/strict';
import {costWarnings} from '../src/costReadiness.js';

test('Only unsettled inputs warn and the master flag masks all details', () => {
  const item={id:1,name:'A',is_available:true};
  const data={soups:[item],sauce_recipes:[item],sauce_ingredients:[item],inventory_usage_rules:[]};
  const rows=[{name:'Water',active:true,kind:'product',unit:'ขวด'}, {name:'Veg',active:true,cost:0},
    {active:false}, {id:'r',name:'Soup',kind:'resource',active:true}];
  const flags={show_costs:true,weighted_sales:true,is_enabled:true};
  assert.equal(costWarnings(rows,data,flags).length,5);
  assert.deepEqual(costWarnings(rows,data,{...flags,show_costs:false}),[]);
  data.inventory_usage_rules=['dry_bowl','soup_bowl','sauce_cup','sauce_spoon'].map(usage_type=>({
    usage_type,active:true,soup_id:1,sauce_recipe_id:1,sauce_ingredient_id:'1',resource_id:'r'}));
  assert.equal(costWarnings(rows,data,flags).length,2);
  rows[0].cost=3;
  rows[3].cost='0.0000';
  assert.deepEqual(costWarnings(rows,data,flags),[]);
  data.inventory_usage_rules[0].active=false;
  assert.match(costWarnings(rows,data,flags)[0],/แห้ง/);
});
