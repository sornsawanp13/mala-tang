// Mirror order_cost_mappings_complete_327. An explicit zero is a recorded cost.
export function costWarnings(rows, data, features) {
  if (!features?.show_costs) return [];
  const warnings = [];
  const rules = data.inventory_usage_rules.filter(rule => rule.active);
  const linked = new Set(rules.map(rule => rule.resource_id));
  for (const row of rows) {
    if (!row.active || row.cost != null) continue;
    if (row.kind === 'resource' && !linked.has(row.id)) continue;
    warnings.push(row.name + (row.kind === 'resource' ? ' · ตรวจต้นทุนรับเข้าหรือผลิต' : ' · กรอกต้นทุนต่อ' + row.unit + ' ในเมนูการเงิน'));
  }
  function checkMapping(list, type, field, label) {
    for (const item of list.filter(item => item.is_available)) {
      if (!rules.some(rule => rule.usage_type === type && String(rule[field]) === String(item.id))) {
        warnings.push(item.name + ' · ยังไม่ผูกการตัดสต็อก' + label);
      }
    }
  }
  if (features.weighted_sales) {
    checkMapping(data.soups, 'soup_bowl', 'soup_id', 'ต่อถ้วยน้ำซุป');
    if (!rules.some(rule => rule.usage_type === 'dry_bowl')) warnings.push('แบบแห้ง · ยังไม่ผูกการตัดสต็อกต่อถ้วยแห้ง');
  }
  if (features.is_enabled) {
    checkMapping(data.sauce_recipes, 'sauce_cup', 'sauce_recipe_id', 'ต่อถ้วยน้ำจิ้ม');
    checkMapping(data.sauce_ingredients, 'sauce_spoon', 'sauce_ingredient_id', 'ต่อช้อน');
  }
  return warnings;
}
