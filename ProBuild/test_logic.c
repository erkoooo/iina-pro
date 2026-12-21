#include "ProLogic.h"
#include <assert.h>
#include <stdio.h>
int main(void) {
  int order[]={10,9,8,7,6,5,4,3,2,1};
  assert(order[pro_neighbor(5,10,true,false)]==4);
  assert(order[pro_neighbor(5,10,false,false)]==6);
  assert(pro_neighbor(0,10,false,true)==9 && pro_neighbor(9,10,true,true)==0);
  assert(pro_neighbor(9,10,true,false)==-1 && pro_neighbor(0,1,true,true)==-1);
  assert(pro_compare(5,4,false)<0 && pro_compare(4,5,true)<0);
  assert(pro_compare(NAN,4,true)>0 && pro_compare(4,NAN,false)<0);
  assert(pro_compare(4,4,false)==0 && pro_compare(NAN,NAN,true)==0);
  for(int j=0;j<256;j++)
    assert(pro_can_trash(j&1,j&2,j&4,j&8,j&16,j&32,j&64,j&128)==(j==51));
  for(int n=1;n<=32;n++)for(int cols=1;cols<=n;cols++) {
    ProBox cells[32];
    for(int i=0;i<n;i++){
      double ratio=i%2?16./9:9./16;
      ProBox a=pro_cell(-1920,25,1920,1055,n,i,cols,8,ratio);
      cells[i]=a;
      assert(a.x>=-1920.0001 && a.y>=24.9999 && a.x+a.width<0.0001 && a.y+a.height<1080.0001);
      assert(fabs(a.width/a.height-ratio)<1e-7);
      for(int k=0;k<i;k++){
        ProBox b=cells[k];
        assert(a.x+a.width<=b.x || b.x+b.width<=a.x || a.y+a.height<=b.y || b.y+b.height<=a.y);
      }
    }
  }
  double h=pro_height(800,450,9./16);
  assert(fabs(h-800)<1e-7 && fabs(pro_height(h*9/16,h,16./9)-450)<1e-7);
  assert(pro_group_command(3,2,false)==1);
  assert(pro_group_command(0,5,false)==2);
  assert(pro_group_command(5,0,true)==3);
  assert(pro_group_command(0,0,true)==0);
  for (int n=0;n<=10;n++) for (int pick=-1;pick<n;pick++){
    int seen[10]={1};
    for(int i=0;i<n;i++){
      int dest=pro_recent_slot(i,pick);
      if(dest<0){assert(i==pick || (pick<0 && i==9));continue;}
      assert(dest<10 && !seen[dest]);
      seen[dest]=1;
    }
    int count=n+((pick<0 && n<10)?1:0);
    for(int i=0;i<count;i++)assert(seen[i]);
  }
  assert(pro_resume_time(8.25,10,false)==8.25);
  assert(pro_resume_time(8.25,10,true)==0);
  assert(pro_resume_time(10,10,false)==0);
  assert(pro_resume_time(NAN,30,false)==0);
  assert(pro_resume_time(-1,30,false)==0);
  assert(pro_resume_time(60,0,false)==60);
  for(int i=0;i<8;i++){
    assert(pro_undo_allowed(i&1,i&2,i&4)==(i==6));
    assert(pro_completion_current(1,1,i&1,i&2,i&4)==(i==7));
    assert(!pro_completion_current(1,2,i&1,i&2,i&4));
  }
  puts("OK: position bounds, undo conditions and delayed completion checks");
  puts("OK: grouped controls, all destination history lengths and selections");
  puts("OK: navigation, sort, 256 trash states, grids, aspect ratios");
}
