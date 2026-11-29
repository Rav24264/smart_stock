"""SAR snapshots, explicit YER prices, idempotency and unit-safe summaries."""
prior_sales=sql("select jsonb_agg(to_jsonb(s) order by id) from public.sales s").stdout
prior_stock=sql("select jsonb_agg(to_jsonb(b) order by id) from public.inventory_batches b").stdout
sql((root/'deployment/supabase/UPGRADE_TO_1_6.sql').read_text(encoding='utf-8'))
assert json.loads(prior_sales)==json.loads(sql("select jsonb_agg(to_jsonb(s)-'currency_code' order by id) from public.sales s").stdout)
assert json.loads(prior_stock)==json.loads(sql("select jsonb_agg(to_jsonb(b) order by id) from public.inventory_batches b").stdout)
passed.append('currency upgrade preserves all historical sale numbers allocations and stock')
check('historical Saudi prices retain their actual currency and original values',"not exists(select 1 from public.sales where currency_code<>'SAR') and not exists(select 1 from public.products where selling_currency<>'SAR' or selling_price<>legacy_sar_selling_price or price_confirmed)")
check('new store currency is YER and previous sale totals are not relabeled',f"(select currency='YER' and currency_revision=1 from public.stores where id='{store}') and (select currency_code='SAR' and total=47 from public.sales where id='{receipt}')")
assert user(multi_command).stdout.strip().splitlines()[-1]==receipt
assert user(f"select public.submit_sale_v2('{store}','{sale_key}',{json_arg(items)},'SAR');").stdout.strip().splitlines()[-1]==receipt
passed.append('old uncertain receipt can be recovered without another stock deduction')
user(f"select public.submit_sale_v2('{store}','{sale_key}',{json_arg(items)},'YER');",ok=False)
passed.append('cached Saudi receipt cannot be represented as Yemeni sale')
unknown_key=str(uuid.uuid4())
assert user(f"select public.lookup_sale('{store}','{unknown_key}',{json_arg(items)}) is null;").stdout.strip().splitlines()[-1]=='t'
passed.append('unknown old request can be resolved without creating a sale')
user(f"select public.submit_sale('{store}','{unknown_key}',{json_arg(items)});",ok=False)
user(f"select public.submit_sale_currency_core('{store}','{unknown_key}',{json_arg(items)});",ok=False)
passed.append('old client and private atomic core cannot bypass currency validation')
user(f"select public.submit_sale_v2('{store}','{unknown_key}',{json_arg(items)},'YER');",ok=False)
check('unpriced Saudi products cannot be sold as Yemeni stock',f"(select remaining_quantity=5 from public.inventory_batches where id='{milk_batch}') and not exists(select 1 from public.sales where idempotency_key='{unknown_key}')")
for product_id,price in [(milk,1000),(other_sale[0][0],500),(other_sale[1][0],2000)]:
    user(f"select public.set_product_price_yer('{store}','{product_id}',{price});")
check('Yemeni repricing preserves the Saudi price snapshot',f"(select selling_price=1000 and selling_currency='YER' and price_confirmed and legacy_sar_selling_price=4 from public.products where id='{milk}')")
user(f"select public.set_product_price_yer('{store}','{milk}',-1);",ok=False)
user(f"select public.set_product_price_yer('{store}','{milk}','NaN'::numeric);",ok=False)
user(f"select public.set_product_price_yer('{store}','{milk}',0.001);",ok=False)
user(f"select public.set_product_price_yer('{store}','{milk}',1);",identity=employee,ok=False)
user(f"select public.set_product_price_yer('{other_store}','{milk}',1);",identity=outsider,ok=False)
passed.append('repricing requires current permission valid amount and tenant ownership')
new_items=[{'product_id':milk,'quantity':2},{'product_id':other_sale[0][0],'quantity':2},{'product_id':other_sale[1][0],'quantity':1}]
yer_key=str(uuid.uuid4());new_command=f"select public.submit_sale_v2('{store}','{yer_key}',{json_arg(new_items)},'YER');"
yer_receipt=user(new_command).stdout.strip().splitlines()[-1]
assert user(new_command).stdout.strip().splitlines()[-1]==yer_receipt
check('new Yemeni sale is priced and deducted atomically exactly once',f"(select total=5000 and currency_code='YER' from public.sales where id='{yer_receipt}') and (select remaining_quantity=3 from public.inventory_batches where id='{milk_batch}') and (select remaining_quantity=0 from public.inventory_batches where id='{other_sale[1][1]}')")
dashboard=json.loads(user(f"select public.dashboard('{store}');").stdout.strip().splitlines()[-1])
assert dashboard['currency']=='YER' and dashboard['today_sales']==5000
passed.append('dashboard never adds historical Saudi totals to Yemeni totals')
user(f"select public.set_product_price_yer('{store}','{milk}',1200);")
assert user(new_command).stdout.strip().splitlines()[-1]==yer_receipt
check('repricing later does not alter a confirmed receipt',f"(select total=5000 from public.sales where id='{yer_receipt}') and (select unit_price=1000 from public.sale_items where sale_id='{yer_receipt}' and product_id='{milk}')")
new_draft={'barcode':'YER-NEW','name':'Yemeni product','selling_price':'750','selling_currency':'YER','purchase_cost':'2','purchase_currency':'SAR','minimum_stock':0,'confirm_price':True,'details':{'ingredients':'original contents'}}
user(f"select public.save_product_v3('{store}',null,{json_arg(new_draft)});",ok=False)
passed.append('new purchase costs cannot be declared in the archived Saudi currency')
new_draft['purchase_currency']='YER'
invalid_draft=dict(new_draft,selling_price='NaN')
user(f"select public.save_product_v3('{store}',null,{json_arg(invalid_draft)});",ok=False)
passed.append('nonfinite prices are rejected before product creation')
priced_id=user(f"select public.save_product_v3('{store}',null,{json_arg(new_draft)});").stdout.strip().splitlines()[-1]
check('new selling prices and supplier costs use Yemeni currency',f"(select selling_currency='YER' and selling_price=750 and purchase_currency='YER' and purchase_cost=2 and price_confirmed from public.products where id='{priced_id}')")
metadata=dict(new_draft);metadata.pop('details');metadata['status']='archived';metadata['confirm_price']=False
user(f"select public.save_product_v3('{store}','{priced_id}',{json_arg(metadata)});")
check('metadata and archival writes preserve existing product contents',f"(select status='archived' and details->>'ingredients'='original contents' from public.products where id='{priced_id}')")
user(f"select public.save_product('{store}',null,{json_arg(new_draft)});",ok=False)
check('currency wrappers and helpers are closed to anonymous callers',"not has_function_privilege('anon','public.submit_sale_v2(uuid,uuid,jsonb,text)','EXECUTE') and not has_function_privilege('authenticated','public.submit_sale_currency_core(uuid,uuid,jsonb)','EXECUTE') and not has_function_privilege('authenticated','public.save_product_currency_core(uuid,uuid,jsonb)','EXECUTE')")
sql((root/'deployment/supabase/UPGRADE_TO_1_6.sql').read_text(encoding='utf-8'),db=pre_currency_database)
assert sql("select to_regprocedure('public.submit_sale_v2(uuid,uuid,jsonb,text)') is not null",db=pre_currency_database).stdout.strip()=='t'
passed.append('one-file currency upgrade supports registration-only database')
sql((root/'deployment/supabase/UPGRADE_TO_1_6.sql').read_text(encoding='utf-8'),ok=False)
passed.append('currency upgrade cannot be repeated accidentally')
