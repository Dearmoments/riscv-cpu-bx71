#include "stdio.h"
#include "string.h"
#include "stdlib.h"
#include "stdint.h"

char path[1024];

int get_file_size(FILE* file_handle)
{
	//获取当前读取文件的位置 进行保存
	unsigned int current_read_position = ftell(file_handle);
	int file_size;
	fseek(file_handle, 0, SEEK_END);
	//获取文件的大小
	file_size = ftell(file_handle);
	//恢复文件原来读取的位置
	fseek(file_handle, current_read_position, SEEK_SET);
	return file_size;
}

int get_fil_path(const char* file, char* path)
{
	int i,index;
	if (file == NULL || path == NULL)
	{
		return 1;
	}
	index = 0;
	for (i = 0; file[i] != '\0'; i++)
	{
		if (file[i] == "\\")
		{
			index = i;
		}
	}
	for (i = 0; i <= index; i++)
	{
		path[i] = file[i];
	}
	path[i] = '\0';
	if (index == 0)
	{
		path[0] = '\0';
	}
	return 0;
}

int write_mif(FILE* dest, uint8_t* buff, uint32_t count)
{
	int i;
	fprintf(dest, "WIDTH=%d;\n", 32);
	fprintf(dest, "DEPTH=%d;\n", 16384);
	fprintf(dest, "ADDRESS_RADIX=%s;\n", "HEX");
	fprintf(dest, "DATA_RADIX=%s;\n", "HEX");
	fprintf(dest, "CONTENT BEGIN\n");
	for (i = 0; i < count; i += 4)
	{
		fprintf(dest, "\t%04X\t:\t%08X;\n", i / 4, (buff[i + 3] << 24) | (buff[i + 2] << 16) | (buff[i + 1] << 8) | (buff[i + 0] << 0));
	}
	fprintf(dest, "END;\n");
}

int main(int argc, char* argv[])
{
	FILE* src, * dest;
	uint32_t file_size,read_count;
	uint8_t* buff=NULL;
	if (argc != 2)
	{
		printf("参数数目应该为1\r\n");/*有一个永远存在的参数,忽略该参数*/
		return 1;
	}
	if (get_fil_path(argv[1], path))
	{
		printf("获取文件路径失败\r\n");/*有一个永远存在的参数,忽略该参数*/
		return 2;
	}
	strcat(path,"bin.mif");
	src = fopen(argv[1], "rb");
	if (src == NULL)
	{
		printf("打开源文件失败\r\n");
		return 3;
	}
	dest = fopen(path, "w");
	if (dest == NULL)
	{
		printf("新建目标文件失败\r\n");
		return 4;
	}
	file_size=get_file_size(src);
	buff = malloc(file_size);
	if (buff == NULL)
	{
		printf("内存不足\r\n");
		return 5;
	}
	read_count=fread(buff, 1, file_size, src);
	printf("读出数据:%d\r\n", read_count);
	write_mif(dest,buff,read_count);
	free(buff);
	fcloseall();
	return 0;
}
