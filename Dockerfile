# syntax=docker/dockerfile:1.3
# It is the base image
FROM centos:7 AS build_base_root
# Set up base OS environment

ENV NML_VERSION 4.2

# Set up base OS environment

# RUN yum -y update

# Install SCL release package and python SCL
RUN yum -y update \
    && yum -y install centos-release-scl \
    && yum -y install --setopt=tsflags=nodocs rh-python36 \
    && yum -y clean all  && rm -rf /var/cache



# Enable rh-python scl binary
COPY entrypoint.sh /usr/bin/entrypoint.sh
RUN chmod +x /usr/bin/entrypoint.sh
ENTRYPOINT [ "/usr/bin/entrypoint.sh" ]

RUN yum -y update \
    && yum -y install file gcc gcc-gfortran gcc-c++ glibc.i686 libgcc.i686 libpng-devel jasper \
    jasper-devel hostname m4 make perl tar bash tcsh time wget which zlib zlib-devel \
    openssh-clients openssh-server net-tools fontconfig libgfortran libXext libXrender \
    sudo epel-release git flex flex-devel byacc \
    && yum -y clean all  && rm -rf /var/cache

# Newer version 9 of GNU compiler, required to fix WRF RRTMG-derivative builds

RUN yum -y update \
    && yum -y install centos-release-scl \
    devtoolset-9 devtoolset-9-gcc devtoolset-9-gcc-gfortran devtoolset-9-gcc-c++ \
    php-devel php-pear ImageMagick ImageMagick-devel \
    && scl enable devtoolset-9 bash \
    && scl enable devtoolset-9 tcsh \
    && yum -y clean all  && rm -rf /var/cache

# RUN yum -y install php-devel php-pear
# RUN yum -y install ImageMagick ImageMagick-devel

RUN groupadd wrf -g 9999
RUN useradd -u 9999 -g wrf -G wheel -M -d /wrf wrfuser
RUN mkdir /wrf \
    &&  chown -R wrfuser:wrf /wrf \
    &&  chmod 6755 /wrf



# Build the libraries with a parallel Make
ARG J=4
ENV J ${J}
#########################################################
# End build_base_root
#########################################################

#########################################################
# Build OpenMPI
#########################################################
FROM build_base_root AS build_open_mpi
RUN mkdir -p /wrf/libs/openmpi/BUILD_DIR
RUN source /opt/rh/devtoolset-9/enable \
    && cd /wrf/libs/openmpi/BUILD_DIR \
    && curl -L -O https://download.open-mpi.org/release/open-mpi/v4.0/openmpi-4.0.0.tar.gz \
    && tar -xf openmpi-4.0.0.tar.gz -C /wrf/libs/openmpi/BUILD_DIR
RUN cd /wrf/libs/openmpi/BUILD_DIR/openmpi-4.0.0 \
    && ./configure --prefix=/usr/local &> /wrf/libs/build_log_openmpi_config \
    && echo dummy printout to keep travis happy openmpi config \
    && make -j ${J} all && make install \
    && echo "make all install | awk 'NR % 1000 == 0'" \
    && echo "make all install &> /wrf/libs/build_log_openmpi_make" \
    && echo dummy printout to keep travis happy openmpi make \
    && cd / \
    && rm -rf /wrf/libs/openmpi/BUILD_DIR
#########################################################
# End build OpenMPI
#########################################################



#########################################################
# Build HDF5 libraries
#########################################################
FROM build_base_root AS build_hdf5
RUN mkdir -p /wrf/libs/hdf5/BUILD_DIR
RUN source /opt/rh/devtoolset-9/enable \
    && cd /wrf/libs/hdf5/BUILD_DIR \
    && git clone --depth 1 --branch "hdf5-1_10_4"  "https://bitbucket.hdfgroup.org/scm/hdffv/hdf5.git" 
    #  && git clone --depth 1 https://bitbucket.hdfgroup.org/scm/hdffv/hdf5.git  \
    #  && cd hdf5 \
    # && git checkout hdf5-1_10_4 \

# Add compiled OpenMPI
COPY --from=build_open_mpi /usr/local /usr/local

RUN cd /wrf/libs/hdf5/BUILD_DIR/hdf5 \
    && ./configure --enable-fortran --enable-cxx --enable-shared --prefix=/usr/local/ &> /wrf/libs/build_log_hdf5_config \
    && echo dummy printout to keep travis happy hdf5 config \
    && make -j ${J} install &> /wrf/libs/build_log_hdf5_make \
    && echo dummy printout to keep travis happy hdf5 make \
    && rm -rf /wrf/libs/hdf5/BUILD_DIR

# To place elsewhere, maybe copies
ENV LD_LIBRARY_PATH /usr/local/lib
#########################################################
# End Build HDF5 libraries
#########################################################

FROM build_base_root as download_data_user

RUN mkdir -p  /wrf/WPS_GEOG /wrf/wrfinput /wrf/wrfoutput \
    &&  chown -R wrfuser:wrf /wrf /wrf/WPS_GEOG /wrf/wrfinput /wrf/wrfoutput /usr/local \
    &&  chmod 6755 /wrf /wrf/WPS_GEOG /wrf/wrfinput /wrf/wrfoutput /usr/local

# Order not true anymore: # all root steps completed above, now below as regular userID wrfuser
USER wrfuser
WORKDIR /wrf

# Download data
ARG argname=tutorial
RUN echo DAVE $argname
RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/src/wps_files/geog_low_res_mandatory.tar.gz | tar -xzC /wrf/WPS_GEOG ; fi
# RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/TUTORIAL_DATA/colorado_march16.new.tar.gz | tar -xzC /wrf/wrfinput ; fi
RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/TUTORIAL_DATA/colorado_march16.tar.gz | tar -xzC /wrf/wrfinput ; fi
RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/src/namelists_v$NML_VERSION.tar.gz  | tar -xzC /wrf/wrfinput ; fi
RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/TUTORIAL_DATA/WRF_NCL_scripts.tar.gz | tar -xzC /wrf ; fi
RUN if [ "$argname" = "regtest" ]  ; then curl -SL https://www2.mmm.ucar.edu/wrf/dave/data_smaller.tar.gz | tar -xzC /wrf ; fi


#########################################################
# Build Build netCDF C libraries
#########################################################
FROM build_base_root AS build_netcdf_base
ENV LD_LIBRARY_PATH /usr/local/lib
RUN yum -y install libcurl-devel zlib-devel
ENV NETCDF /wrf/libs/netcdf
RUN mkdir -p ${NETCDF}/BUILD_DIR
RUN source /opt/rh/devtoolset-9/enable \
    && cd ${NETCDF}/BUILD_DIR \
    && curl -L -O https://github.com/Unidata/netcdf-c/archive/v4.6.2.tar.gz \
    && curl -L -O https://github.com/Unidata/netcdf-fortran/archive/v4.4.5.tar.gz \
    && curl -L -O https://github.com/Unidata/netcdf4-python/archive/v1.5.3rel.tar.gz 

COPY --from=build_hdf5 /usr/local /usr/local

# FROM build_netcdf_base AS build_netcdf_c
RUN source /opt/rh/devtoolset-9/enable \
    && cd ${NETCDF}/BUILD_DIR \
    # && curl -L -O https://github.com/Unidata/netcdf-c/archive/v4.6.2.tar.gz \
    # && curl -L -O https://github.com/Unidata/netcdf-fortran/archive/v4.4.5.tar.gz \
    # && curl -L -O https://github.com/Unidata/netcdf4-python/archive/v1.5.3rel.tar.gz \
    && tar -xf v4.6.2.tar.gz \
    && cd netcdf-c-4.6.2 \
    && ./configure --enable-shared --prefix=${NETCDF} &> /wrf/libs/build_log_ncc_config \
    && echo dummy printout to keep travis happy ncc config \
    && make -j ${J} install &> /wrf/libs/build_log_ncc_make \
    && echo dummy printout to keep travis happy ncc make


# Build netCDF Fortran libraries
# FROM build_netcdf_c AS build_netcdf_f
# #still need to copy built c library from build_netcdf_c
RUN source /opt/rh/devtoolset-9/enable \
    && env \
    && cd ${NETCDF}/BUILD_DIR \
    && tar -xf v4.4.5.tar.gz \
    && cd netcdf-fortran-4.4.5/ \
    && export LD_LIBRARY_PATH=${NETCDF}/lib:${LD_LIBRARY_PATH} \
    && CPPFLAGS=-I${NETCDF}/include LDFLAGS=-L${NETCDF}/lib ./configure --enable-shared --prefix=${NETCDF} &> /wrf/libs/build_log_ncf_config \
    && echo dummy printout to keep travis happy ncf config \
    && make -j ${J} install &> /wrf/libs/build_log_ncf_make \
    && echo dummy printout to keep travis happy ncf make

# Setup up python3.6
# FROM build_netcdf_c AS build_netcdf_python
# still need to copy built c library from build_netcdf_c
RUN yum -y install python36 \
    && yum -y install python36-devel \
    && yum -y install python36-pip \
    && yum -y install python36-setuptools \
    && easy_install-3.6 pip \
    && python3.6 -m pip install numpy \
    && python3.6 -m pip install --upgrade pip \
    && python3.6 -m pip install --upgrade setuptools
RUN ldconfig -v

# Build netCDF4-python libraries
RUN source /opt/rh/devtoolset-9/enable \
    && cd ${NETCDF}/BUILD_DIR \
    && tar -xf v1.5.3rel.tar.gz \
    && cd netcdf4-python-1.5.3rel/ \
    && export LD_LIBRARY_PATH=${NETCDF}/lib:${LD_LIBRARY_PATH} \
    && export NETCDF4_DIR=${NETCDF} \
    && export HDF5_DIR=/usr/local \
    && python3.6 -m pip install wheel \
    && python3.6 setup.py build \
    && CPPFLAGS="-I${NETCDF}/include -I/usr/local/include" LDFLAGS="-L${NETCDF}/lib -L/usr/local/lib" python3.6 setup.py install \
    && echo dummy printout to keep travis happy ncf4-python install

# Would need to be able to select everywhere that the setup.py placed files to copy them in the output layer.

# Download NCL
FROM build_base_root as build_ncl
RUN mkdir -p /wrf/ncl_ncarg
RUN chmod 6755 /wrf/ncl_ncarg
RUN cd /wrf/ncl_ncarg \
    && curl -L -O https://www.earthsystemgrid.org/api/v1/dataset/ncl.630.1/file/ncl_ncarg-6.3.0.Linux_CentOS7.0_x86_64_nodap_gcc482.tar.gz \
    && tar -xzvf ncl_ncarg-6.3.0.Linux_CentOS7.0_x86_64_nodap_gcc482.tar.gz --directory /usr/local \
    && rm -rf ncl_ncarg-6.3.0.Linux_CentOS7.0_x86_64_nodap_gcc482.tar.gz \
    && cd / \
    && rm -rf /wrf/ncl_ncarg
ENV NCARG_ROOT /usr/local





FROM build_netcdf_base as build_base

RUN mkdir -p /var/run/sshd \
    && ssh-keygen -A \
    && sed -i 's/#PermitRootLogin yes/PermitRootLogin yes/g' /etc/ssh/sshd_config \
    && sed -i 's/#RSAAuthentication yes/RSAAuthentication yes/g' /etc/ssh/sshd_config \
    && sed -i 's/#PubkeyAuthentication yes/PubkeyAuthentication yes/g' /etc/ssh/sshd_config

RUN mkdir -p  /wrf/WPS_GEOG /wrf/wrfinput /wrf/wrfoutput \
    &&  chown -R wrfuser:wrf /wrf /wrf/WPS_GEOG /wrf/wrfinput /wrf/wrfoutput /usr/local \
    &&  chmod 6755 /wrf /wrf/WPS_GEOG /wrf/wrfinput /wrf/wrfoutput /usr/local

ENV NETCDF /wrf/libs/netcdf
ENV NCARG_ROOT /usr/local
COPY --from=build_open_mpi /usr/local /usr/local
COPY --from=build_hdf5 /usr/local /usr/local
COPY --from=build_ncl /usr/local /usr/local

COPY --from=build_open_mpi /wrf /wrf
COPY --from=build_hdf5 /wrf /wrf

#Configure dynamic linker run-time bindings
RUN ldconfig -v

# Set environment for interactive container shells
RUN echo export LDFLAGS="-lm" >> /etc/bashrc \
    && echo export NETCDF=${NETCDF} >> /etc/bashrc \
    && echo export JASPERINC=/usr/include/jasper/ >> /etc/bashrc \
    && echo export JASPERLIB=/usr/lib64/ >> /etc/bashrc \
    && echo export LD_LIBRARY_PATH="/opt/rh/devtoolset-9/root/usr/lib/gcc/x86_64-redhat-linux/9:/usr/lib64/openmpi/lib:${NETCDF}/lib:${LD_LIBRARY_PATH}" >> /etc/bashrc  \
    && echo export PATH=".:/opt/rh/devtoolset-9/root/usr/bin:/usr/lib64/openmpi/bin:${NETCDF}/bin:$PATH" >> /etc/bashrc

RUN echo setenv LDFLAGS "-lm" >> /etc/csh.cshrc \
    && echo setenv NETCDF "${NETCDF}" >> /etc/csh.cshrc \
    && echo setenv JASPERINC "/usr/include/jasper/" >> /etc/csh.cshrc \
    && echo setenv JASPERLIB "/usr/lib64/" >> /etc/csh.cshrc \
    && echo setenv LD_LIBRARY_PATH "/opt/rh/devtoolset-9/root/usr/lib/gcc/x86_64-redhat-linux/9:/usr/lib64/openmpi/lib:${NETCDF}/lib:${LD_LIBRARY_PATH}" >> /etc/csh.cshrc \
    && echo setenv PATH ".:/opt/rh/devtoolset-9/root/usr/bin:/usr/lib64/openmpi/bin:${NETCDF}/bin:$PATH" >> /etc/csh.cshrc

RUN mkdir /wrf/.ssh ; echo "StrictHostKeyChecking no" > /wrf/.ssh/config
COPY default-mca-params.conf /wrf/.openmpi/mca-params.conf
RUN mkdir -p /wrf/.openmpi
RUN chown -R wrfuser:wrf /wrf/

# all root steps completed above, now below as regular userID wrfuser
USER wrfuser
WORKDIR /wrf

ENV JASPERINC /usr/include/jasper
ENV JASPERLIB /usr/lib64
ENV NETCDF_classic 1
ENV LD_LIBRARY_PATH /opt/rh/devtoolset-9/root/usr/lib/gcc/x86_64-redhat-linux/9:/usr/lib64/openmpi/lib:${NETCDF}/lib:${LD_LIBRARY_PATH}
ENV PATH  .:/opt/rh/devtoolset-9/root/usr/bin:/usr/lib64/openmpi/bin:${NETCDF}/bin:$PATH

COPY --from=download_data_user /wrf /wrf

# # Download data
# ARG argname=tutorial
# RUN echo DAVE $argname
# RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/src/wps_files/geog_low_res_mandatory.tar.gz | tar -xzC /wrf/WPS_GEOG ; fi
# RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/TUTORIAL_DATA/colorado_march16.new.tar.gz | tar -xzC /wrf/wrfinput ; fi
# RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/src/namelists_v$NML_VERSION.tar.gz  | tar -xzC /wrf/wrfinput ; fi
# RUN if [ "$argname" = "tutorial" ] ; then curl -SL https://www2.mmm.ucar.edu/wrf/TUTORIAL_DATA/WRF_NCL_scripts.tar.gz | tar -xzC /wrf ; fi
# RUN if [ "$argname" = "regtest" ]  ; then curl -SL https://www2.mmm.ucar.edu/wrf/dave/data_smaller.tar.gz | tar -xzC /wrf ; fi

RUN ssh-keygen -f /wrf/.ssh/id_rsa -t rsa -N '' \
    && chmod 600 /wrf/.ssh/config \
    && chmod 700 /wrf/.ssh \
    && cp /wrf/.ssh/id_rsa.pub /wrf/.ssh/authorized_keys
#


###########################
# Get the build arguments #
###########################
ARG BUILD_DATE
ARG BUILD_REVISION
ARG BUILD_VERSION

#################################################
# Set ENV values used for debugging the version #
#################################################
ENV BUILD_DATE=$BUILD_DATE \
    BUILD_REVISION=$BUILD_REVISION \
    BUILD_VERSION=$BUILD_VERSION

#########################################
# Label the instance and set maintainer #
#########################################
LABEL \
    maintainer="Dave Gill <gill@ucar.edu>" \
    org.opencontainers.image.authors="gill@ucar.edu, Edouard Choinière" \
    org.opencontainers.image.source="https://github.com/davegill/wrf-coop" \
    org.opencontainers.image.documentation="https://github.com/wrf-model/Users_Guide" \
    org.opencontainers.image.url="https://github.com/wrf-model/WRF" \
    org.opencontainers.image.created=$BUILD_DATE \
    org.opencontainers.image.revision=$BUILD_REVISION \
    org.opencontainers.image.version=$BUILD_VERSION \
    org.opencontainers.image.vendor="Dave Gill" \
    org.opencontainers.image.description="Base image container for WRF https://github.com/wrf-model/WRF" 
