import test from 'node:test';
import assert from 'node:assert/strict';
import {markdown,filterClips,samples} from '../src/notebook.js';

test('preview and member notes filter on category and search across fields',()=>{
  assert.equal(filterClips(samples).length,4);
  assert.equal(filterClips(samples,'','观察练习').length,2);
  assert.equal(filterClips(samples,'灯塔','海岸手记').length,1);
  assert.equal(filterClips(samples,'灯塔','观察练习').length,0);
  assert.equal(filterClips([{title:'Small ID',tag:'',content:'place'}],'id','未分类').length,1);
});
test('Markdown export preserves Unicode, boundaries and quoted text as content',()=>{
  const result=markdown([{title:'旅行 [海风]',tag:'风景',content:'上岸\n\n<script>\n# 页码'},{title:'第二份',content:'3.14',tag:''}]);
  assert.equal(result.match(/^## /gm).length,2);
  assert(!result.includes('\n<script>'));
  assert(result.includes('    上岸\n    \n    <script>\n    # 页码'));
  assert(result.includes('未分类'));
});
