/*
 * CODEDOC（2026-07-06）：
 * 项目：34 RISC-V CPU。
 * 作用：算术指令测试，是本项目的关键代码阅读入口。
 * 说明：配套技术文档见“项目技术文档”目录。
 */
int sequence(int i)
{
  if(i==0||i==1)
  {
    return 1;
  }
  else
  {
    return sequence(i-1)+sequence(i-2);
  }
}

int main(void)
{
  unsigned int *p=(unsigned int *)0x1;
  int i;
  for(i=0;i<10;i++)
  {
    p[i]=sequence(i)*1.5;
  }
  return 0;
}
