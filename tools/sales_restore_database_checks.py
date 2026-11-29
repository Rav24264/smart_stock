"""Stock conversion and a real atomic 5 milk / 5 juice / 1 cheese SQL sale."""
sql((root/'deployment/supabase/UPGRADE_TO_1_5.sql').read_text(encoding='utf-8'))
check('tracked stock conversion RPC not executable by anonymous',"not has_function_privilege('anon','public.receive_tracked_batch(uuid,uuid,bigint,integer)','EXECUTE')")
tracked=str(uuid.uuid4());tracked_payload={'barcode':'SALE-MILK','name':'Milk sale','expiration_date':sql('select public.store_today(\''+store+'\')+30').stdout.strip(),'notes':'Existing tracked milk','details':{}}
user(f"select public.sync_catalog_entry('{store}','{tracked}','{uuid.uuid4()}',0,{json_arg(tracked_payload)});")
milk=sql(f"select product_id from public.expiry_entries where id='{tracked}'").stdout.strip()
user(f"select public.save_product('{store}','{milk}',{json_arg(dict(tracked_payload,selling_price='4.00',minimum_stock=0))});")
tracked_version=sql(f"select version from public.expiry_entries where id='{tracked}'").stdout.strip()
for qty,version,actor in [(0,tracked_version,owner),(10,int(tracked_version)+1,owner),(10,tracked_version,employee)]:
    user(f"select public.receive_tracked_batch('{store}','{tracked}',{version},{qty});",identity=actor,ok=False)
check('invalid conversion requests leave old record and stock intact',f"(select stock_batch_id is null and not deleted from public.expiry_entries where id='{tracked}') and not exists(select 1 from public.inventory_batches where product_id='{milk}')")
user(f"select public.receive_tracked_batch('{other_store}','{tracked}',{tracked_version},10);",identity=outsider,ok=False)
passed.append('tracked conversion cannot cross tenant boundary')
conversion=f"select public.receive_tracked_batch('{store}','{tracked}',{tracked_version},10);"
preserved_alert=sql(f"insert into public.expiration_alerts(store_id,expiry_entry_id,stage,title,body) values('{store}','{tracked}',30,'Tracked due','Existing delivery') returning id").stdout.strip().splitlines()[0]
sql(f"insert into public.notification_deliveries(alert_id,device_id,status,sent_at) select '{preserved_alert}',id,'sent',now() from public.device_tokens where user_id='{owner}' limit 1;")
with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
    converted=list(pool.map(lambda _:user(conversion).stdout.strip().splitlines()[-1],range(2)))
assert converted[0]==converted[1];milk_batch=converted[0]
check('concurrent stock conversion creates one receipt and quantity',f"(select count(*)=1 and sum(received_quantity)=10 and sum(remaining_quantity)=10 from public.inventory_batches where product_id='{milk}') and (select count(*)=1 from public.inventory_movements where batch_id='{milk_batch}' and kind='received')")
check('converted batch retains dates notes and one catalog row',f"(select notes='Existing tracked milk' and expiration_date='{tracked_payload['expiration_date']}'::date from public.inventory_batches where id='{milk_batch}') and (select count(*)=1 from public.catalog_expiry_entries where product_id='{milk}' and not deleted)")
check('conversion preserves alert ID and already sent delivery status',f"(select batch_id='{milk_batch}' and expiry_entry_id is null from public.expiration_alerts where id='{preserved_alert}') and exists(select 1 from public.notification_deliveries where alert_id='{preserved_alert}' and status='sent')")
user(f"select public.receive_tracked_batch('{store}','{tracked}',{tracked_version},11);",ok=False)
passed.append('conversion retries cannot change received quantity')
current_version=sql(f"select version from public.expiry_entries where id='{tracked}'").stdout.strip()
user(f"select public.sync_catalog_entry('{store}','{tracked}','{uuid.uuid4()}',{current_version},{json_arg(tracked_payload)});",ok=False)
check('old tracked backup cannot resurrect duplicate physical stock',f"(select deleted and stock_batch_id='{milk_batch}' from public.expiry_entries where id='{tracked}')")
other_sale=[]
for barcode,name,price,quantity in [('SALE-JUICE','Juice sale','3.00',10),('SALE-CHEESE','Cheese sale','12.00',2)]:
    p=user(f"select public.save_product('{store}',null,{json_arg({'barcode':barcode,'name':name,'selling_price':price,'minimum_stock':0})});").stdout.strip().splitlines()[-1]
    b=user(f"select public.add_batch('{store}','{p}',{quantity},public.store_today('{store}')+30,null);").stdout.strip().splitlines()[-1]
    other_sale.append((p,b))
items=[{'product_id':milk,'quantity':5},{'product_id':other_sale[0][0],'quantity':5},{'product_id':other_sale[1][0],'quantity':1}]
sale_key=str(uuid.uuid4());multi_command=f"select public.submit_sale('{store}','{sale_key}',{json_arg(items)});"
receipt=user(multi_command).stdout.strip().splitlines()[-1]
assert user(multi_command).stdout.strip().splitlines()[-1]==receipt
check('5 milk 5 juice 1 cheese sale deducts each stock exactly once',f"(select remaining_quantity=5 from public.inventory_batches where id='{milk_batch}') and (select remaining_quantity=5 from public.inventory_batches where id='{other_sale[0][1]}') and (select remaining_quantity=1 from public.inventory_batches where id='{other_sale[1][1]}')")
check('multi product receipt uses real prices and complete allocations',f"(select total=47.00 from public.sales where id='{receipt}') and (select count(*)=3 and sum(quantity)=11 from public.sale_items where sale_id='{receipt}') and (select sum(a.quantity)=11 from public.sale_batch_allocations a join public.sale_items i on i.id=a.sale_item_id where i.sale_id='{receipt}')")
bad_items=[{'product_id':milk,'quantity':1},{'product_id':other_sale[1][0],'quantity':2}]
user(f"select public.submit_sale('{store}','{uuid.uuid4()}',{json_arg(bad_items)});",ok=False)
check('insufficient line rolls back entire mixed basket',f"(select remaining_quantity=5 from public.inventory_batches where id='{milk_batch}') and (select remaining_quantity=1 from public.inventory_batches where id='{other_sale[1][1]}')")
sql((root/'deployment/supabase/UPGRADE_TO_1_5.sql').read_text(encoding='utf-8'),db=pre_sales_database)
assert sql("select to_regprocedure('public.receive_tracked_batch(uuid,uuid,bigint,integer)') is not null",db=pre_sales_database).stdout.strip()=='t'
passed.append('one file 1.5 upgrade supports original registration database without 12 or 13')
sql((root/'deployment/supabase/UPGRADE_TO_1_5.sql').read_text(encoding='utf-8'),ok=False)
passed.append('repeated 1.5 installer rejects safely')
