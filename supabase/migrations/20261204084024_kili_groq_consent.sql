-- Keep existing consent records and the deployed metering logic intact.
do $migration$
declare
  definition text := pg_get_functiondef('public.kili_assistant_clock(uuid,uuid,text)'::regprocedure);
begin
  if strpos(definition, quote_literal('assistant-openai-1')) = 0 then
    raise exception 'Unexpected assistant clock consent revision';
  end if;
  execute replace(definition, quote_literal('assistant-openai-1'), quote_literal('assistant-groq-1'));
end
$migration$;
